//! `kore://` URLs the iPhone opens Kore with (a pairing QR code scanned with
//! the Camera app), for the frontend to act on. The widget's own URLs go to
//! the recording plugin instead (see `RunEvent::Opened` in `lib.rs`).
//!
//! A URL that launches the app arrives before the webview listens, so URLs
//! queue here until the frontend takes them, and an event tells a running
//! frontend to take them now. The shell only carries them: what a URL means
//! is decided in TypeScript. Only the iPhone is opened with URLs; on the Mac
//! the queue stays empty.

use std::sync::{Mutex, MutexGuard, PoisonError};

/// Event telling the frontend that [`opened_urls_take`] has something.
#[cfg(mobile)]
pub const OPENED_URL_EVENT: &str = "app:opened-url";

/// At most this many URLs wait; older ones are dropped first.
#[cfg(any(mobile, test))]
const MAX_QUEUED: usize = 8;

#[derive(Default)]
pub struct OpenedUrls(Mutex<Vec<String>>);

impl OpenedUrls {
    fn lock(&self) -> MutexGuard<'_, Vec<String>> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Queue `url`, dropping the oldest past [`MAX_QUEUED`].
    #[cfg(any(mobile, test))]
    pub fn push(&self, url: String) {
        let mut queue = self.lock();
        queue.push(url);
        let overflow = queue.len().saturating_sub(MAX_QUEUED);
        queue.drain(..overflow);
    }

    fn take(&self) -> Vec<String> {
        std::mem::take(&mut *self.lock())
    }
}

/// Command: every queued URL, oldest first; the queue is left empty.
#[tauri::command]
pub fn opened_urls_take(state: tauri::State<OpenedUrls>) -> Vec<String> {
    state.take()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_the_newest_urls_in_order_and_drains_once() {
        let urls = OpenedUrls::default();
        for index in 0..MAX_QUEUED + 2 {
            urls.push(format!("kore://pair?{index}"));
        }
        let taken = urls.take();
        assert_eq!(taken.len(), MAX_QUEUED);
        assert_eq!(taken.first().map(String::as_str), Some("kore://pair?2"));
        assert!(urls.take().is_empty());
    }
}

//! iPhone: show a sign-in page in an in-app Safari sheet
//! (`SFSafariViewController`) over Kore.
//!
//! OAuth providers that redirect to a `127.0.0.1` loopback listener
//! (`oauth_loopback.rs`) need Kore to stay in the foreground while the user
//! signs in: iOS suspends a backgrounded app, and its listener with it. Safari
//! proper would background Kore; this sheet keeps it active. Desktop opens the
//! system browser instead, so these commands refuse there.

use crate::error::{AppError, AppResult};

#[cfg(target_os = "ios")]
mod imp {
    use std::cell::RefCell;

    use block2::Block;
    use objc2::rc::{Allocated, Retained};
    use objc2::runtime::AnyObject;
    use objc2::{class, msg_send};
    use objc2_foundation::NSString;

    #[link(name = "SafariServices", kind = "framework")]
    extern "C" {}

    thread_local! {
        /// The sheet on screen, so a finished sign-in can dismiss it. Main
        /// thread only, like every UIKit object.
        static SHEET: RefCell<Option<Retained<AnyObject>>> = const { RefCell::new(None) };
    }

    /// # Safety
    /// `controller` must be the webview's live `UIViewController`, and this
    /// must run on the main thread.
    pub unsafe fn present(controller: *mut AnyObject, url: &str) {
        let Some(controller) = controller.as_ref() else {
            return;
        };
        dismiss();
        let url_string = NSString::from_str(url);
        let ns_url: Option<Retained<AnyObject>> =
            msg_send![class!(NSURL), URLWithString: &*url_string];
        let Some(ns_url) = ns_url else {
            return;
        };
        let allocated: Allocated<AnyObject> = msg_send![class!(SFSafariViewController), alloc];
        let sheet: Retained<AnyObject> = msg_send![allocated, initWithURL: &*ns_url];
        let _: () = msg_send![
            controller,
            presentViewController: &*sheet,
            animated: true,
            completion: Option::<&Block<dyn Fn()>>::None
        ];
        SHEET.with(|slot| *slot.borrow_mut() = Some(sheet));
    }

    /// Main thread only. Idempotent: a later call finds no sheet.
    pub fn dismiss() {
        let Some(sheet) = SHEET.with(|slot| slot.borrow_mut().take()) else {
            return;
        };
        // SAFETY: main thread, and `sheet` is a live view controller.
        unsafe {
            let _: () = msg_send![
                &sheet,
                dismissViewControllerAnimated: true,
                completion: Option::<&Block<dyn Fn()>>::None
            ];
        }
    }
}

/// Command: present `url` (https only) in the in-app sheet. iPhone only.
#[cfg(target_os = "ios")]
#[tauri::command]
pub async fn auth_sheet_open(window: tauri::WebviewWindow, url: String) -> AppResult<()> {
    if !url.starts_with("https://") {
        return Err(AppError::io("the sign-in sheet only opens https pages"));
    }
    window
        .with_webview(move |webview| {
            // SAFETY: `with_webview` runs on the main thread with the live
            // webview, whose view controller hosts the sheet.
            unsafe { imp::present(webview.view_controller().cast(), &url) }
        })
        .map_err(|err| AppError::io(err.to_string()))
}

/// Command: dismiss the in-app sheet, if one is showing. iPhone only.
#[cfg(target_os = "ios")]
#[tauri::command]
pub async fn auth_sheet_close(app: tauri::AppHandle) -> AppResult<()> {
    app.run_on_main_thread(imp::dismiss)
        .map_err(|err| AppError::io(err.to_string()))
}

/// Command: desktop has no sheet; the system browser does this job there.
#[cfg(not(target_os = "ios"))]
#[tauri::command]
pub async fn auth_sheet_open(url: String) -> AppResult<()> {
    let _ = url;
    Err(AppError::io("the in-app sign-in sheet is iPhone only"))
}

/// Command: nothing to dismiss on desktop.
#[cfg(not(target_os = "ios"))]
#[tauri::command]
pub async fn auth_sheet_close() -> AppResult<()> {
    Ok(())
}

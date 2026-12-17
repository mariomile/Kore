//! Let the Mac webview draw at the display's own refresh rate.
//!
//! WKWebView ships with WebKit's `PreferPageRenderingUpdatesNear60FPSEnabled`
//! on: page rendering (animation frames, the editor's caret, the page's
//! painted updates) is paced near 60 fps whatever the screen does. On a 120 Hz
//! ProMotion screen those updates land on every other refresh while macOS
//! scrolls and composites at the screen's rate, and the mismatch reads as
//! judder. It disappears while the screen is being recorded, which holds the
//! display at a steady rate. Safari turns the preference off; WKWebView
//! exposes it only through WebKit's private feature list, which Kore already
//! relies on (`macOSPrivateApi`, Developer ID distribution only).
//!
//! Best effort: where the feature list or the key is missing (a WebKit that
//! dropped the cap, or renamed it) nothing changes and the webview keeps
//! WebKit's own pacing.

const FEATURE_KEY: &str = "PreferPageRenderingUpdatesNear60FPSEnabled";

/// Turn the 60 fps pacing off for `webview`. Safe to call more than once.
pub fn unlock(webview: &tauri::Webview) {
    let result = webview.with_webview(|platform| {
        // SAFETY: `with_webview` runs on the main thread with the live
        // WKWebView.
        unsafe { imp::unlock(platform.inner().cast()) }
    });
    if let Err(err) = result {
        tracing::debug!(error = %err, "frame rate: webview unavailable");
    }
}

mod imp {
    use objc2::rc::Retained;
    use objc2::runtime::AnyObject;
    use objc2::{class, msg_send, sel};
    use objc2_foundation::NSString;

    use super::FEATURE_KEY;

    /// # Safety
    /// `webview` must be a live `WKWebView`, and this must run on the main
    /// thread.
    pub unsafe fn unlock(webview: *mut AnyObject) {
        let Some(webview) = webview.as_ref() else {
            return;
        };
        let configuration: Option<Retained<AnyObject>> = msg_send![webview, configuration];
        let Some(configuration) = configuration else {
            return;
        };
        let preferences: Option<Retained<AnyObject>> = msg_send![&configuration, preferences];
        let Some(preferences) = preferences else {
            return;
        };
        let class = class!(WKPreferences);
        if !class.metaclass().responds_to(sel!(_features))
            || !preferences
                .class()
                .responds_to(sel!(_setEnabled:forFeature:))
        {
            tracing::info!("frame rate: WebKit has no feature list; keeping its pacing");
            return;
        }
        let features: Option<Retained<AnyObject>> = msg_send![class, _features];
        let Some(features) = features else {
            return;
        };
        let count: usize = msg_send![&features, count];
        for index in 0..count {
            let feature: Retained<AnyObject> = msg_send![&features, objectAtIndex: index];
            if !feature.class().responds_to(sel!(key)) {
                continue;
            }
            let key: Option<Retained<NSString>> = msg_send![&feature, key];
            if key.is_some_and(|key| key.to_string() == FEATURE_KEY) {
                let _: () = msg_send![&preferences, _setEnabled: false, forFeature: &*feature];
                tracing::info!("frame rate: webview paced by the display");
                return;
            }
        }
        tracing::info!("frame rate: no 60 fps cap in this WebKit");
    }
}

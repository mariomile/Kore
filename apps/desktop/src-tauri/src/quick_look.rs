//! iPhone: show a vault file in Apple's own viewer (`QLPreviewController`)
//! over Kore, instead of handing it to another app.
//!
//! The webview can't show a whole PDF on iOS (a framed PDF draws its first
//! page only, without zoom), and opening the file's URL leaves Kore. Quick
//! Look is the viewer Files and Mail use: every page, pinch zoom, search,
//! and the share sheet, with Done back to the note. It also previews Office
//! documents, Keynote, images and more, so every vault file the system can
//! show opens here; anything else still goes to the system's app.

#[cfg(target_os = "ios")]
mod imp {
    use std::cell::RefCell;
    use std::path::Path;

    use block2::Block;
    use objc2::rc::Retained;
    use objc2::runtime::AnyObject;
    use objc2::{class, define_class, msg_send, DefinedClass, MainThreadMarker, MainThreadOnly};
    use objc2_foundation::{NSObject, NSObjectProtocol, NSString};

    #[link(name = "QuickLook", kind = "framework")]
    extern "C" {}

    define_class!(
        // SAFETY: NSObject has no subclassing requirements, and the class
        // does not implement Drop.
        #[unsafe(super(NSObject))]
        #[thread_kind = MainThreadOnly]
        #[name = "KoreQuickLookSource"]
        #[ivars = Retained<AnyObject>]
        /// The one-item data source: Quick Look asks it for the file's URL.
        struct PreviewSource;

        impl PreviewSource {
            #[unsafe(method(numberOfPreviewItemsInPreviewController:))]
            fn item_count(&self, _controller: *mut AnyObject) -> isize {
                1
            }

            #[unsafe(method(previewController:previewItemAtIndex:))]
            fn item(&self, _controller: *mut AnyObject, _index: isize) -> *mut AnyObject {
                // An NSURL is a preview item. Returned unretained: the
                // source owns it for as long as the controller shows it.
                Retained::as_ptr(self.ivars()).cast_mut()
            }
        }

        unsafe impl NSObjectProtocol for PreviewSource {}
    );

    thread_local! {
        /// The data source of the viewer on screen: Quick Look holds it
        /// weakly, so Kore keeps it until the next preview replaces it.
        static SOURCE: RefCell<Option<Retained<PreviewSource>>> = const { RefCell::new(None) };
    }

    /// Present `path` in Quick Look. False when Quick Look can't preview it
    /// (the caller then hands the file to the system), or nothing could be
    /// presented.
    ///
    /// # Safety
    /// `controller` must be the webview's live `UIViewController`, and this
    /// must run on the main thread.
    pub unsafe fn present(controller: *mut AnyObject, path: &Path) -> bool {
        let (Some(controller), Some(mtm)) = (controller.as_ref(), MainThreadMarker::new()) else {
            return false;
        };
        let path = NSString::from_str(&path.to_string_lossy());
        let url: Option<Retained<AnyObject>> = msg_send![class!(NSURL), fileURLWithPath: &*path];
        let Some(url) = url else {
            return false;
        };
        let previewable: bool = msg_send![class!(QLPreviewController), canPreviewItem: &*url];
        if !previewable {
            return false;
        }
        let source = mtm.alloc::<PreviewSource>().set_ivars(url);
        let source: Retained<PreviewSource> = msg_send![super(source), init];
        let viewer: Retained<AnyObject> = msg_send![class!(QLPreviewController), new];
        let _: () = msg_send![&viewer, setDataSource: &*source];
        let _: () = msg_send![
            controller,
            presentViewController: &*viewer,
            animated: true,
            completion: Option::<&Block<dyn Fn()>>::None
        ];
        SOURCE.with(|slot| *slot.borrow_mut() = Some(source));
        true
    }
}

#[cfg(target_os = "ios")]
pub(crate) use imp::present;

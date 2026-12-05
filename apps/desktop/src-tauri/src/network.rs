//! Whether the current network is metered: cellular, a personal hotspot, or
//! Low Data Mode. Policy (what to hold back on such a network) lives in
//! TypeScript; this only reports the path. Only the iPhone has a metered
//! network worth asking about; every other build reports `false`.

/// Whether the current network path is expensive or constrained.
#[tauri::command]
pub async fn network_is_expensive() -> bool {
    tauri::async_runtime::spawn_blocking(imp::is_expensive)
        .await
        .unwrap_or(false)
}

#[cfg(target_os = "ios")]
mod imp {
    use std::ffi::c_void;
    use std::sync::mpsc;
    use std::time::Duration;

    use block2::{Block, RcBlock};
    use dispatch2::DispatchQueue;

    /// An `nw_*` object (Network.framework's C API).
    type NwObject = *mut c_void;

    #[link(name = "Network", kind = "framework")]
    extern "C" {
        fn nw_path_monitor_create() -> NwObject;
        fn nw_path_monitor_set_queue(monitor: NwObject, queue: &DispatchQueue);
        fn nw_path_monitor_set_update_handler(monitor: NwObject, handler: &Block<dyn Fn(NwObject)>);
        fn nw_path_monitor_start(monitor: NwObject);
        fn nw_path_monitor_cancel(monitor: NwObject);
        fn nw_path_is_expensive(path: NwObject) -> bool;
        fn nw_path_is_constrained(path: NwObject) -> bool;
        fn nw_release(object: NwObject);
    }

    /// How long to wait for the monitor's first path. It reports the current
    /// path at once; a silent monitor counts as not metered.
    const FIRST_PATH_TIMEOUT: Duration = Duration::from_secs(2);

    /// The current path, read once from a short-lived path monitor.
    pub fn is_expensive() -> bool {
        let (sender, receiver) = mpsc::sync_channel(1);
        let handler = RcBlock::new(move |path: NwObject| {
            // SAFETY: Network passes a live path for the duration of the call.
            let metered = unsafe { nw_path_is_expensive(path) || nw_path_is_constrained(path) };
            let _ = sender.try_send(metered);
        });
        let queue = DispatchQueue::new("app.kore.network-path", None);
        // SAFETY: the monitor is created, used and released here; Network
        // copies the handler block and retains the queue.
        unsafe {
            let monitor = nw_path_monitor_create();
            nw_path_monitor_set_queue(monitor, &queue);
            nw_path_monitor_set_update_handler(monitor, &handler);
            nw_path_monitor_start(monitor);
            let metered = receiver.recv_timeout(FIRST_PATH_TIMEOUT).unwrap_or(false);
            nw_path_monitor_cancel(monitor);
            nw_release(monitor);
            metered
        }
    }
}

#[cfg(not(target_os = "ios"))]
mod imp {
    pub fn is_expensive() -> bool {
        false
    }
}

//! The Kore desktop shell: native primitives only.
//!
//! Per the architecture conventions, Rust owns *capabilities* (file IO, SQLite,
//! watching, recents) and TypeScript (`@kore/core`) owns *policy and
//! composition* — a command here never encodes product rules beyond the
//! primitive it exposes. Each module wires one capability:
//! [`fs`] (graph file IO), [`db`] (SQLite index), [`watcher`] (file events),
//! [`recents`] (recent-graphs store), [`settings`] (user settings store),
//! [`secrets`] (OS keychain), [`git`] (backup/sync primitives),
//! [`capture`] (link-capture inbox + native-messaging host plumbing),
//! [`skill`] (per-graph agent-skill install under `~/.agents/skills/`),
//! [`calendar`] (read-only Apple Calendar access),
//! [`contacts`] (live Apple Contacts lookups),
//! [`menu`] (the macOS app menu, incl. Paste and Match Style),
//! [`error`] (the shared error contract).

mod agent_activity;
mod agent_cli;
mod app_dir;
mod auth_sheet;
mod background_task;
mod blocking;
mod calendar;
mod capture;
mod capture_fetch;
mod capture_shared;
mod conflict;
mod contacts;
mod db;
mod devtools;
mod diagnostics;
mod error;
mod flavor;
mod fs;
mod git;
mod graph_gitignore;
mod haptics;
mod icloud;
mod kit_script;
mod launch_cover;
mod library;
mod link_preview;
#[cfg(desktop)]
mod liquid_glass;
mod logs;
mod mcp_clients;
mod menu;
mod network;
mod oauth_loopback;
mod opened_urls;
mod process_memory;
mod process_tree;
mod proposals;
mod quick_look;
mod quit;
mod raster;
mod recents;
mod remote_mcp;
mod routine_script;
mod runtime;
mod secrets;
mod settings;
mod skill;
#[cfg(target_os = "macos")]
mod wake;
mod windows;
mod workspace_layout;

// The watcher and the in-app PTY are desktop capabilities (Plan 19): mobile
// swaps in stand-ins with the identical command surface, so the
// `invoke_handler` list below needs no platform branches. The embedding
// runtime runs everywhere (`kore-embed` brings its own stand-in where
// llama.cpp does not run).
#[cfg(desktop)]
mod browser;
#[cfg(mobile)]
#[path = "browser_mobile.rs"]
mod browser;
mod embed;
mod embed_batch;
#[cfg(all(test, desktop, target_os = "macos"))]
mod embed_bench;
#[cfg(desktop)]
mod pty;
#[cfg(mobile)]
#[path = "pty_mobile.rs"]
mod pty;
#[cfg(desktop)]
mod watcher;
#[cfg(mobile)]
#[path = "watcher_mobile.rs"]
mod watcher;

use tauri::{Emitter, Manager};

/// Returns the application version from Tauri's resolved package metadata.
///
/// The canonical round-trip example for the IPC boundary: the frontend reaches
/// it only through `@kore/core`'s typed, zod-validated `getAppVersion`.
#[tauri::command]
fn app_version<R: tauri::Runtime>(app: tauri::AppHandle<R>) -> String {
    app.package_info().version.to_string()
}

#[cfg(test)]
mod app_metadata_tests {
    use super::app_version;

    #[test]
    fn app_metadata_uses_tauri_package_info() {
        let mut context = tauri::test::mock_context(tauri::test::noop_assets());
        context.package_info_mut().version = "7.8.9-beta.4".parse().expect("valid version");
        let app = tauri::test::mock_builder()
            .build(context)
            .expect("mock app");

        assert_eq!(app_version(app.handle().clone()), "7.8.9-beta.4");
    }
}

#[cfg(test)]
mod capability_tests {
    #[test]
    fn desktop_capability_allows_main_window_hide() {
        let capability: serde_json::Value =
            serde_json::from_str(include_str!("../capabilities/default.json"))
                .expect("valid default capability");
        let permissions = capability["permissions"]
            .as_array()
            .expect("capability permissions");

        assert!(permissions
            .iter()
            .any(|permission| permission.as_str() == Some("core:window:allow-hide")));

        let windows = capability["windows"]
            .as_array()
            .expect("capability windows");
        assert!(windows
            .iter()
            .any(|label| label.as_str() == Some("quick-capture")));
    }
}

/// Which UI family this build serves. The frontend's root gate (Plan 19)
/// switches between the desktop and mobile surface trees on this answer.
#[tauri::command]
fn app_platform() -> &'static str {
    if cfg!(target_os = "ios") {
        "ios"
    } else if cfg!(target_os = "android") {
        "android"
    } else {
        "desktop"
    }
}

/// How long the iPhone launch cover may wait for the main page's load event
/// before lifting anyway (`launch_cover`).
#[cfg(target_os = "ios")]
const LAUNCH_COVER_FALLBACK: std::time::Duration = std::time::Duration::from_secs(5);

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    // Launch timing: the page-load hook below logs how long the main window
    // took to load from here (the webview adds its own milestones).
    #[cfg(desktop)]
    let process_start = std::time::Instant::now();
    let context = tauri::generate_context!();

    // Before any thread exists: libgit2's options are process globals, and
    // the embedding runtime's environment is read by ggml's Metal backend.
    git::configure_network_timeouts();
    git::mark_process_start();
    kore_embed::prepare_process();

    // Before any plugin or command reads a directory or the keychain: pick
    // the flavor's shared names (the dev build keeps its own config and
    // keychain entries, see `flavor.rs`).
    flavor::init(&context.config().identifier);

    // Move the pre-rename `app.lore.*` data folder into place before any
    // plugin or command reads it (see `app_dir.rs`). Mobile installs never
    // had one: a new bundle id is a new sandbox.
    #[cfg(desktop)]
    app_dir::migrate_legacy_data_dir(&context.config().identifier);

    let builder = tauri::Builder::default();

    // Single-instance must be the first plugin so a second launch is caught
    // before any other state spins up: its `deep-link` feature hands the
    // launching instance's `kore://` URL to the deep-link plugin, and the
    // callback re-focuses the running window. macOS delivers scheme opens to
    // the running app natively; this is the Windows/Linux equivalent.
    #[cfg(desktop)]
    let builder = builder.plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
        windows::surface_main_window(app);
    }));

    // Logging comes first after single-instance so the other plugins' setup
    // already logs to the file (see `logs.rs`).
    let builder = builder
        .plugin(logs::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_notification::init())
        .plugin(tauri_plugin_http::init());

    // Deep links (`kore://`) are desktop-only for now: the scheme is
    // registered at bundle time (`plugins.deep-link` in tauri.conf.json) and
    // the frontend consumes URLs through `onOpenUrl`.
    #[cfg(desktop)]
    let builder = builder.plugin(tauri_plugin_deep_link::init());

    // Where the bundle doesn't register the scheme, do it at runtime: Linux
    // desktop entries, and Windows dev builds (the installer writes the
    // registry keys in production; macOS reads CFBundleURLTypes). Best-effort
    // — a headless Linux box without xdg-mime must not fail the launch.
    #[cfg(any(target_os = "linux", all(windows, debug_assertions)))]
    let builder = builder.setup(|app| {
        use tauri_plugin_deep_link::DeepLinkExt;
        if let Err(err) = app.deep_link().register_all() {
            tracing::warn!(error = %err, "deep-link scheme registration failed");
        }
        Ok(())
    });

    // Auto-update is desktop-only: updates verify against the minisign pubkey
    // in tauri.conf.json (`plugins.updater`), and `process` provides the
    // post-install relaunch. Mobile updates go through the app stores.
    // Window-state restore is likewise meaningless on mobile (one fullscreen
    // webview, no window frames to remember). The main window starts hidden
    // (`visible: false` in tauri.conf.json) so this plugin can restore its
    // geometry before first paint — avoiding a visible jump. Visibility is
    // deliberately not persistent: shutdown and updater relaunches can observe
    // a transiently hidden window, which must not suppress every later launch.
    // The page-load hook below reveals it once the webview paints its first
    // frame, so `theme-init.js` has applied the OS-preferred `.dark` scope
    // before the window becomes visible — otherwise WKWebView flashes its
    // default white backing between show() and the first HTML paint.
    #[cfg(desktop)]
    let builder = builder
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_process::init())
        .plugin(
            // Note windows are excluded from state tracking: they cascade
            // fresh from their opener, and their content-hashed labels would
            // otherwise accrete in the state file forever.
            tauri_plugin_window_state::Builder::default()
                .with_state_flags(windows::restorable_window_state_flags())
                .with_filter(|label| {
                    !label.starts_with(windows::NOTE_WINDOW_PREFIX)
                        && label != windows::QUICK_CAPTURE_LABEL
                })
                .build(),
        )
        .plugin(tauri_plugin_global_shortcut::Builder::new().build());

    // Reveal the main window on `PageLoadEvent::Finished`, not on
    // `RunEvent::Ready`. Ready only guarantees plugin init + window-state
    // geometry restore have finished — it does not wait for the webview to
    // load the frontend, so on warm launches WKWebView is still on its
    // default white backing when show() runs, producing the intermittent
    // startup flash. Note windows already gate on Finished the same way
    // (see `open_note_window` in windows.rs). `Once` fires exactly on the
    // first Finished so reloads (⌘R, dev HMR, webview crash recovery)
    // never re-steal focus. `on_page_load` also fires for note windows;
    // filter by label so this handler only reveals the main one. Ready still
    // matters as the point where the fallback reveal is armed, below.
    #[cfg(desktop)]
    let revealed_main = std::sync::Arc::new(std::sync::Once::new());

    #[cfg(desktop)]
    let builder = {
        let revealed = std::sync::Arc::clone(&revealed_main);
        builder.on_page_load(move |webview, payload| {
            if !matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                return;
            }
            match settings::load_settings() {
                Ok(doc) => liquid_glass::sync_from_settings(webview.app_handle(), &doc),
                Err(err) => tracing::warn!(error = ?err, "settings load failed; Liquid Glass was not applied"),
            }
            if webview.label() != windows::MAIN_WINDOW_LABEL {
                return;
            }
            revealed.call_once(|| {
                tracing::info!(
                    "launch: main window loaded {} ms after process start",
                    process_start.elapsed().as_millis()
                );
                windows::surface_main_window(webview.app_handle());
            });
        })
    };

    // The keyboard bridge (Plan 19, decision 8) is mobile-only: desktop has
    // no software keyboard to track. (Sharing uses the webview's Web Share
    // API, so it needs no native plugin; haptics ride this plugin's
    // `haptic` command.)
    #[cfg(mobile)]
    let builder = builder.plugin(tauri_plugin_keyboard::init());

    // The native audio-memo recorder is mobile-only too: desktop records
    // through the webview's MediaRecorder (`use-audio-recorder.ts`), while
    // mobile capture must survive the webview (interruptions, backgrounding),
    // so it runs on AVAudioRecorder behind this plugin.
    #[cfg(mobile)]
    let builder = builder.plugin(tauri_plugin_recording::init());

    // The main window starts hidden (`visible: false`); desktop reveals it
    // from the page-load hook above after restoring geometry, but mobile has
    // no window-state plugin, so show it here or the UI would never appear.
    // On iPhone the launch screen's look is also carried over the webview
    // until the page has loaded (`launch_cover`), so launch never shows a
    // white or empty frame between the native screen and the web splash.
    #[cfg(mobile)]
    let builder = builder.setup(|app| {
        if let Some(window) = app.get_webview_window(windows::MAIN_WINDOW_LABEL) {
            #[cfg(target_os = "ios")]
            launch_cover::install(&window);
            window.show()?;
        }
        // Never strand the app behind the cover if the load event is lost.
        #[cfg(target_os = "ios")]
        {
            let handle = app.handle().clone();
            std::thread::spawn(move || {
                std::thread::sleep(LAUNCH_COVER_FALLBACK);
                launch_cover::reveal(&handle);
            });
        }
        Ok(())
    });

    // Lift the iPhone launch cover once the main page has loaded: by then
    // index.html's boot splash shows the same mark underneath.
    #[cfg(target_os = "ios")]
    let builder = builder.on_page_load(|webview, payload| {
        if matches!(payload.event(), tauri::webview::PageLoadEvent::Finished)
            && webview.label() == windows::MAIN_WINDOW_LABEL
        {
            launch_cover::reveal(webview.app_handle());
        }
    });

    builder
        // Serves note images (`assets/…`) to the webview. Registered as an
        // *asynchronous* protocol on purpose: WebKit delivers custom-scheme
        // requests on the main thread, and a synchronous handler (like the
        // built-in `asset:` protocol this replaces) freezes the whole app for
        // the duration of every uncached read — seconds on iOS, where a first
        // read can wait on an iCloud download.
        .register_asynchronous_uri_scheme_protocol(
            fs::asset_protocol::SCHEME,
            fs::asset_protocol::handle,
        )
        .manage(fs::GraphState::default())
        .manage(background_task::BackgroundTaskState::default())
        .manage(fs::vault_copy::VaultCopies::default())
        .manage(fs::assets::AssetUploads::default())
        .manage(db::IndexState::default())
        .manage(watcher::WatcherState::default())
        .manage(quit::QuitState::default())
        .manage(opened_urls::OpenedUrls::default())
        .manage(windows::WindowInit::default())
        .manage(embed::EmbedState::default())
        .manage(agent_cli::AgentCliState::default())
        .manage(remote_mcp::RemoteMcpState::default())
        .manage(agent_cli::AgentCliStdinState::default())
        .manage(browser::BrowserState::default())
        .manage(pty::PtyState::default())
        .manage(runtime::AgentRunLockState::default())
        .manage(routine_script::RoutineScriptState::default())
        .invoke_handler(tauri::generate_handler![
            app_version,
            app_platform,
            opened_urls::opened_urls_take,
            db::backup::graph_backup_export,
            db::backup::graph_backup_restore,
            background_task::background_task_begin,
            background_task::background_task_end,
            agent_cli::agent_cli_check,
            agent_cli::agent_cli_run,
            agent_cli::agent_cli_stop,
            agent_cli::agent_cli_send,
            agent_cli::agent_cli_stdin_close,
            routine_script::routine_script_prepare,
            routine_script::routine_script_stop,
            routine_script::routine_script_run,
            kit_script::kit_script_run,
            kit_script::kit_script_status,
            kit_script::kit_script_trust,
            kit_script::kit_upgrade,
            runtime::agent_run_lock_acquire,
            runtime::agent_run_lock_release,
            runtime::agent_run_lock_reset,
            runtime::routine_run_mark_started,
            runtime::routine_run_mark_finished,
            runtime::routine_run_inflight,
            icloud::storage::mobile_storage,
            icloud::storage::mobile_storage_local,
            icloud::storage::icloud_download_pending,
            icloud::storage::icloud_pending_count,
            icloud::storage::icloud_request_downloads,
            icloud::storage::icloud_status,
            icloud::storage::icloud_adopt_graph,
            icloud::sweep::icloud_conflicts_scan,
            icloud::watch::icloud_watch_start,
            icloud::watch::icloud_watch_stop,
            fs::graph_open,
            fs::graph_create,
            fs::graph_delete,
            fs::note_read,
            fs::note_read_local,
            fs::note_create,
            fs::note_write,
            fs::asset_write,
            fs::asset_read,
            fs::asset_read_binary,
            fs::asset_content_identity,
            fs::audio_memo_delete,
            fs::transcript_cache_read,
            fs::transcript_cache_write,
            fs::workspace_state_write,
            fs::vault_settings_read,
            fs::vault_settings_write,
            fs::asset_open,
            fs::asset_pdf_pages,
            fs::asset_reveal,
            fs::export_write,
            fs::vault_copy::vault_copy_tree,
            fs::vault_copy::vault_copy_write,
            fs::vault_copy::vault_copy_commit,
            haptics::haptic_feedback,
            fs::assets::asset_upload_begin,
            fs::assets::asset_upload_append,
            fs::assets::asset_upload_commit,
            fs::assets::asset_upload_commit_path,
            fs::assets::asset_upload_abort,
            fs::assets::asset_import,
            fs::chat_attachments::chat_attachment_write,
            fs::chat_attachments::chat_attachment_read,
            fs::chat_attachments::chat_attachments_delete,
            fs::dir_list,
            fs::note_exists,
            fs::note_delete,
            fs::list_files,
            fs::folders::list_folders,
            fs::folders::folder_create,
            fs::folders::folder_move,
            fs::folders::folder_delete,
            fs::folders::folder_reveal,
            fs::vault_scan_stats,
            fs::list_attachments,
            fs::obsidian_config_read,
            recents::recent_graphs,
            recents::forget_recent,
            settings::settings_load,
            settings::settings_save,
            workspace_layout::workspace_layout_load,
            workspace_layout::workspace_layout_save,
            library::library_roots,
            library::library_list,
            library::library_read,
            skill::skill_status,
            skill::skill_install,
            skill::skill_uninstall,
            mcp_clients::mcp_client_servers,
            mcp_clients::mcp_client_connect,
            remote_mcp::remote_mcp_start,
            remote_mcp::remote_mcp_stop,
            remote_mcp::remote_mcp_status,
            remote_mcp::tailscale_run,
            proposals::proposals_run,
            secrets::secret_set,
            secrets::secret_get,
            secrets::secret_delete,
            oauth_loopback::oauth_loopback_start,
            oauth_loopback::oauth_loopback_wait,
            auth_sheet::auth_sheet_open,
            auth_sheet::auth_sheet_close,
            db::index_open,
            db::index_apply,
            db::index_apply_batch,
            db::index_remove,
            db::index_remove_batch,
            db::index_clear,
            db::index_move,
            db::index_tag_types_resolve,
            db::index_reconcile_scan,
            db::index_touch,
            db::note_move_indexed,
            db::index_meta_set,
            db::db_query,
            db::db_query_batch,
            db::chat_message_save,
            db::chat_conversation_delete,
            db::chat_conversation_rename,
            db::embed_apply,
            db::embed_remove,
            embed::embed_status,
            embed::embed_ensure,
            embed::embed_texts,
            embed::embed_release,
            embed::embed_model_downloaded,
            network::network_is_expensive,
            watcher::watch_start,
            watcher::watch_stop,
            menu::menu_install_paste_and_match_style,
            calendar::calendar_authorization_status,
            calendar::calendar_request_access,
            calendar::calendar_list_calendars,
            calendar::calendar_list_events,
            contacts::contacts_authorization_status,
            contacts::contacts_request_access,
            contacts::contacts_lookup_by_email,
            contacts::contacts_lookup_by_name,
            capture::capture_host_register,
            capture::capture_inbox_list,
            capture::capture_inbox_spool,
            capture::capture_inbox_read,
            capture::capture_inbox_remove,
            capture::capture_inbox_reject,
            capture::capture_inbox_import,
            capture_shared::capture_shared_inbox_relay,
            capture_shared::share_targets_write,
            capture::capture_screenshot_promote,
            capture::capture_link_preview,
            capture_fetch::capture_meta_fetch,
            capture_fetch::capture_oembed_fetch,
            capture_fetch::capture_data_fetch,
            capture_fetch::capture_image_fetch,
            git::git_status,
            git::git_setup,
            git::git_disconnect,
            git::git_clone,
            git::git_commit_all,
            git::git_commit_paths,
            git::git_activity,
            git::git_blame,
            git::git_undo_preview,
            agent_activity::agent_activity_since,
            git::git_agent_writes,
            git::git_agent_writes_clear,
            git::git_fetch,
            git::git_merge_remote,
            git::git_sync_deletions,
            git::git_push,
            git::git_note_history,
            git::git_agent_snapshot,
            git::git_changed_since,
            git::git_note_version,
            quit::quit_confirm,
            quit::flush_windows,
            windows::open_note_window,
            windows::open_browser_window,
            browser::browser_embed_show,
            browser::browser_embed_bounds,
            browser::browser_embed_hide,
            browser::browser_embed_close,
            browser::browser_embed_navigate,
            browser::browser_embed_back,
            browser::browser_embed_forward,
            browser::browser_embed_reload,
            browser::browser_embed_open,
            browser::browser_embed_read,
            pty::pty_open,
            pty::pty_write,
            pty::pty_ack,
            pty::pty_resize,
            pty::pty_close,
            windows::quick_capture_show,
            windows::quick_capture_hide,
            windows::window_bootstrap,
            windows::close_note_windows,
            devtools::toggle_devtools,
            logs::log_webview,
            logs::logs_reveal,
            diagnostics::memory_report,
        ])
        .build(context)
        .expect("error while building tauri application")
        .run(move |app, event| match &event {
            // Ready no longer reveals the main window — the page-load hook
            // above does, once the webview has painted. It is still the first
            // point where the window and an app handle both exist, so arm the
            // fallback that reveals it anyway if that load never finishes.
            // (Arming from `.setup()` would silently replace the deep-link
            // registration hook, which Tauri stores as a single callback.)
            #[cfg(desktop)]
            tauri::RunEvent::Ready => {
                // Wake-from-sleep is the one moment external iCloud writes
                // can land without the FSEvents watcher seeing them; the
                // observer asks the frontend for one full reconcile per wake
                // (wake.rs).
                #[cfg(target_os = "macos")]
                wake::install(app);
                // The webview's own routine interval throttles with a hidden
                // window; the native minute tick keeps schedules firing.
                runtime::spawn_routine_tick(app);
                // Best-effort: a taken binding must not fail the launch.
                // Arming from `.setup()` would replace the deep-link hook.
                match settings::load_settings() {
                    Ok(doc) => {
                        windows::sync_quick_capture_shortcut(app, &doc);
                    }
                    Err(err) => {
                        tracing::warn!(
                            error = ?err,
                            "settings load failed; registering default quick-capture shortcut"
                        );
                        windows::sync_quick_capture_shortcut(app, &Default::default());
                    }
                }
                let app = app.clone();
                windows::arm_reveal_fallback(
                    &revealed_main,
                    windows::MAIN_WINDOW_LABEL,
                    move || {
                        windows::surface_main_window(&app);
                    },
                );
            }
            // Clicking the Dock icon is macOS's recovery path when an app has
            // no visible windows. Surface the hidden/minimized main window,
            // or recreate it after an unexpected destruction.
            #[cfg(target_os = "macos")]
            tauri::RunEvent::Reopen {
                has_visible_windows,
                ..
            } => {
                if !*has_visible_windows
                    || app
                        .get_webview_window(windows::MAIN_WINDOW_LABEL)
                        .is_none()
                {
                    windows::reopen_main_window(app);
                }
            }
            // The widgets open `kore://record-audio` (start a memo) and
            // `kore://daily` (show today's note); hand them to the recording
            // plugin's persisted action queue (the V1 handshake) so the
            // request survives webview churn and cold starts. Any other
            // `kore://` URL queues for the frontend (`opened_urls`). Desktop
            // scheme opens flow through tauri-plugin-deep-link instead.
            #[cfg(any(target_os = "macos", target_os = "ios"))]
            tauri::RunEvent::Opened { urls } => {
                #[cfg(mobile)]
                for url in urls {
                    let action = match (url.scheme(), url.host_str()) {
                        ("kore", Some("record-audio")) => Some("recordAudio"),
                        ("kore", Some("daily")) => Some("openDaily"),
                        _ => None,
                    };
                    if action.is_none() && url.scheme() == "kore" {
                        // Anything else is the frontend's (a pairing link).
                        app.state::<opened_urls::OpenedUrls>().push(url.to_string());
                        if let Err(err) = app.emit(opened_urls::OPENED_URL_EVENT, ()) {
                            tracing::warn!(error = %err, "announcing an opened URL failed");
                        }
                    }
                    if let Some(action) = action {
                        // This callback runs on the main thread, and
                        // `run_mobile_plugin` blocks its caller until the
                        // Swift command resolves — which `queueAction` does
                        // from the main queue. Calling it inline deadlocks
                        // the main thread (the watchdog then kills the app),
                        // so queue from a worker thread instead.
                        let app = app.clone();
                        tauri::async_runtime::spawn_blocking(move || {
                            use tauri_plugin_recording::RecordingExt;
                            if let Err(err) = app.recording().queue_action(action) {
                                tracing::warn!(error = %err, action, "queueing a widget action failed");
                            }
                        });
                    }
                }
                #[cfg(not(mobile))]
                let _ = urls;
            }
            tauri::RunEvent::ExitRequested { code, api, .. } => {
                // A user/OS-initiated quit (⌘Q — no exit code) with live
                // webviews defers so the frontend can flush dirty note
                // buffers (`app:quit-requested` → `quit_confirm`). The
                // handshake is armed with the webview count: every window
                // flushes its own buffers, and only the last confirmation
                // exits (quit.rs). An exit carrying a code is that final
                // confirm itself; with no webview left the window-close path
                // has already flushed.
                let quit = app.state::<quit::QuitState>();
                let windows: Vec<String> = app.webview_windows().keys().cloned().collect();
                if code.is_none() && !windows.is_empty() {
                    api.prevent_exit();
                    quit.arm(windows);
                    let _ = app.emit(quit::QUIT_REQUESTED_EVENT, ());
                }
            }
            // Last stop before the process goes away: every helper Kore
            // started — agent CLI runs with their MCP servers, open
            // terminals with whatever is running inside them — dies with the
            // app. Orphaned subtrees would otherwise keep their memory for
            // as long as the user's session lasts, with no window left to
            // stop them from (see `process_tree`).
            tauri::RunEvent::Exit => {
                app.state::<routine_script::RoutineScriptState>().cancel_all();
                app.state::<agent_cli::AgentCliState>().terminate_all();
                app.state::<remote_mcp::RemoteMcpState>().shutdown();
                app.state::<pty::PtyState>().close_all();
            }
            tauri::RunEvent::WindowEvent {
                label,
                event: tauri::WindowEvent::Destroyed,
                ..
            } => {
                // A window destroyed mid-handshake (user closed it while the
                // quit flush ran) can no longer confirm — settle its label or
                // the surviving windows' quit would hang forever.
                let quit = app.state::<quit::QuitState>();
                if let Some(conclusion) = quit.settle(label) {
                    quit::conclude(app, conclusion);
                }
                // A destroyed webview can never release the run-lock leases
                // it holds or waits on — sweep them, or the lock would stay
                // wedged for every surviving window.
                app.state::<runtime::AgentRunLockState>().drop_window(label);
                // Note windows adopt the main window's graph session and
                // degrade silently without it (no indexing, sync, or rename
                // propagation) — they close with their owner. `close()`, not
                // `destroy()`: each child's close-requested flush still runs,
                // exactly like ⌘W (docs/multi-window.md).
                if label == windows::MAIN_WINDOW_LABEL {
                    for (child_label, child) in app.webview_windows() {
                        if child_label.starts_with(windows::NOTE_WINDOW_PREFIX)
                            || child_label == windows::QUICK_CAPTURE_LABEL
                        {
                            let _ = child.close();
                        }
                    }
                }
            }
            _ => {}
        });
}

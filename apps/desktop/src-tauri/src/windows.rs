//! Secondary note windows (modifier-click or command → its own window, Plan 06).
//!
//! The shell owns *creation* only: one preferred window per deep-link target,
//! plus the one-shot bootstrap a secondary webview calls to adopt the
//! already-open graph. A target normally receives a content-addressed label;
//! when that label belongs to the invoking window, a distinct suffixed label
//! becomes the new preferred destination. Adoption is strictly a read — the
//! note window must never re-run `graph_open`/`index_open`, whose generation
//! bumps would strand every command the main window has pinned to the current
//! sessions.

use std::collections::{HashMap, HashSet};
use std::hash::{Hash, Hasher};
use std::sync::{Arc, Mutex, MutexGuard, Once, OnceLock};

use serde::Serialize;
use tauri::{Emitter, Manager, State, WebviewUrl, WebviewWindowBuilder};

use crate::db::{self, IndexState};
use crate::error::{AppError, AppResult};
use crate::fs::{self, GraphInfo, GraphState};
use crate::quit::QuitState;

/// App-wide note-window registry.
///
/// `preferred_destinations` separates a target's current destination from a
/// window's immutable Tauri label. That matters after a note window navigates:
/// modifier-opening its original target must create a distinct window rather
/// than reusing the invoking window. `pending_bootstraps` remains one-shot and
/// is drained by the destination's first `window_bootstrap` call. The separate
/// creation gate serializes Tauri's non-atomic window-label check and insert;
/// bootstrap deliberately never takes that gate.
#[derive(Default)]
pub struct WindowInit {
    registry: Mutex<WindowRegistry>,
    creation: Mutex<()>,
}

#[derive(Default)]
struct WindowRegistry {
    preferred_destinations: HashMap<String, String>,
    pending_bootstraps: HashMap<String, String>,
}

#[derive(Debug, Eq, PartialEq)]
enum WindowOpenPlan {
    Focus(String),
    Create(String),
}

/// The main window's label (Tauri's default for the config-declared window).
pub const MAIN_WINDOW_LABEL: &str = "main";

/// Note-window labels carry this prefix; the capability files grant `note-*`
/// and the window-state plugin filters it out (geometry is cascaded fresh,
/// and hash labels would otherwise accrete in the state file forever).
pub const NOTE_WINDOW_PREFIX: &str = "note-";

/// Browser-window labels carry this prefix. It deliberately matches NO
/// capability file: a browser window hosts arbitrary remote content, so it
/// must never hold IPC permissions — combined with Tauri's default of not
/// exposing IPC to remote URLs at all, the page gets a plain webview and
/// nothing else.
pub const BROWSER_WINDOW_PREFIX: &str = "browser-";

/// Mini window the desktop global shortcut raises to append a line to today.
pub const QUICK_CAPTURE_LABEL: &str = "quick-capture";

/// Event delivered when an already-open target is requested again: the window
/// may have navigated elsewhere since it opened, so a focus alone could
/// surface the wrong note — the payload (the deep link) re-navigates it to the
/// requested target.
const WINDOW_NAVIGATE_EVENT: &str = "window:navigate";

/// Window properties that survive a desktop restart.
///
/// Visibility is intentionally absent. The main window starts hidden while
/// geometry restores, and shutdown or updater relaunches can otherwise persist
/// that temporary state and leave every subsequent launch hidden.
#[cfg(desktop)]
pub(crate) fn restorable_window_state_flags() -> tauri_plugin_window_state::StateFlags {
    use tauri_plugin_window_state::StateFlags;

    StateFlags::SIZE
        | StateFlags::POSITION
        | StateFlags::MAXIMIZED
        | StateFlags::DECORATIONS
        | StateFlags::FULLSCREEN
}

/// `--surface-app` in the `:root` scope of
/// `design-system/tokens/colors.css` (`#f7f7f8`).
const SURFACE_APP_LIGHT: tauri::webview::Color = tauri::webview::Color(247, 247, 248, 255);

/// `--surface-app` in the `.dark` scope of
/// `design-system/tokens/colors.css` (`#101013`).
const SURFACE_APP_DARK: tauri::webview::Color = tauri::webview::Color(16, 16, 19, 255);

/// Resolve the OS-preferred theme background for `window`. Values mirror
/// `--surface-app` so the native layer matches the first webview paint;
/// `native_background_matches_the_surface_app_token` keeps them from drifting
/// out of step with the stylesheet.
fn theme_background_color<R: tauri::Runtime>(window: &tauri::Window<R>) -> tauri::webview::Color {
    use tauri::Theme;

    match window.theme() {
        Ok(Theme::Dark) => SURFACE_APP_DARK,
        _ => SURFACE_APP_LIGHT,
    }
}

/// Paint the native window in the OS-preferred theme color before its first
/// reveal. Without this, the webview layer paints white for the frames between
/// `show()` and the frontend applying the design-system's `.dark` scope, so a
/// dark-mode user sees a white-to-dark flash. macOS's webview layer ignores
/// `set_background_color` — the paired theme script
/// (`apps/desktop/public/theme-init.js`, loaded from `index.html`) handles
/// that side.
#[cfg(desktop)]
fn apply_theme_background<R: tauri::Runtime>(window: &tauri::WebviewWindow<R>) {
    if let Err(err) =
        window.set_background_color(Some(theme_background_color(&window.as_ref().window())))
    {
        tracing::warn!(error = %err, label = window.label(), "failed to set window background color");
    }
}

/// How long a window waits for its first reveal before revealing itself anyway.
#[cfg(desktop)]
pub(crate) const REVEAL_FALLBACK_DELAY: std::time::Duration = std::time::Duration::from_secs(5);

/// How long the main window waits, after its page loads, for the frontend to
/// report its first screen before revealing itself anyway.
#[cfg(desktop)]
pub(crate) const FIRST_SCREEN_FALLBACK_DELAY: std::time::Duration =
    std::time::Duration::from_secs(1);

/// The one-time reveal of the main window at launch.
///
/// The window stays hidden until the frontend reports its first real screen
/// (the open vault or the chooser) through [`reveal_main_window`], so a fast
/// launch goes straight to the app instead of flashing the boot splash. Two
/// fallbacks reveal it anyway: [`FIRST_SCREEN_FALLBACK_DELAY`] after the page
/// loads, for a slow vault open (the splash then shows and fades as before),
/// and [`REVEAL_FALLBACK_DELAY`] after `RunEvent::Ready`, for a page that
/// never loads. Whichever arrives first wins; the rest are no-ops.
#[cfg(desktop)]
pub(crate) struct MainWindowReveal(Arc<Once>);

// `Once` has no `Default` on the pinned toolchain.
#[cfg(desktop)]
impl Default for MainWindowReveal {
    fn default() -> Self {
        Self(Arc::new(Once::new()))
    }
}

#[cfg(desktop)]
impl MainWindowReveal {
    pub(crate) fn reveal<R: tauri::Runtime>(&self, app: &tauri::AppHandle<R>) {
        self.0.call_once(|| surface_hidden_main_window(app));
    }

    pub(crate) fn arm_fallback<R: tauri::Runtime>(
        &self,
        app: &tauri::AppHandle<R>,
        delay: std::time::Duration,
    ) {
        let app = app.clone();
        arm_reveal_fallback(&self.0, MAIN_WINDOW_LABEL, delay, move || {
            surface_hidden_main_window(&app);
        });
    }
}

/// Surface the main window unless it is already on screen: a Dock click or a
/// second launch may have shown it before the launch reveal, and the reveal
/// must not steal focus back from whatever the user did since.
#[cfg(desktop)]
fn surface_hidden_main_window<R: tauri::Runtime>(app: &tauri::AppHandle<R>) {
    let Some(window) = app.get_webview_window(MAIN_WINDOW_LABEL) else {
        return;
    };
    if window.is_visible().unwrap_or(false) {
        return;
    }
    surface_window(&window);
}

/// Command: the main window's first screen is on the page, so show the
/// window. Only the main window's own call counts (note windows and the
/// capture bar load the same page); later calls do nothing. A no-op on
/// mobile, whose single window is shown at setup.
#[tauri::command]
pub fn reveal_main_window<R: tauri::Runtime>(window: tauri::WebviewWindow<R>) {
    #[cfg(desktop)]
    if window.label() == MAIN_WINDOW_LABEL {
        let app = window.app_handle();
        app.state::<MainWindowReveal>().reveal(app);
    }
    #[cfg(mobile)]
    let _ = window;
}

/// Reveal a window even if its regular reveal never arrives.
///
/// Windows build hidden and reveal once their content is ready, which trades
/// the startup flash for a dependency on that moment arriving. Without this
/// fallback a webview that never gets there strands its window hidden
/// forever: the main window makes the launch look like it silently did
/// nothing (macOS can recover through a Dock click, but Windows and Linux
/// have no equivalent for a window with no taskbar entry), and a note window
/// is worse still — the registry keeps its entry, so every later open of that
/// target focuses a window nobody can see.
///
/// `gate` is the window's reveal `Once`, so whichever path arrives first wins
/// and the others become no-ops. Tauri window handles proxy to the event
/// loop, making the reveal safe from this thread; once the app has shut down
/// the calls simply fail and are logged.
#[cfg(desktop)]
pub(crate) fn arm_reveal_fallback<F>(
    gate: &Arc<Once>,
    label: &str,
    delay: std::time::Duration,
    reveal: F,
) where
    F: FnOnce() + Send + 'static,
{
    let gate = Arc::clone(gate);
    let label = label.to_owned();
    std::thread::spawn(move || {
        std::thread::sleep(delay);
        gate.call_once(|| {
            tracing::warn!(label = %label, "window not revealed in time; revealing it anyway");
            reveal();
        });
    });
}

/// Show and focus a freshly built note window. Unlike `surface_window` this
/// skips unminimize and the background repaint: the window has never been on
/// screen, and its background was seeded at build time.
fn reveal_note_window<R: tauri::Runtime>(window: &tauri::WebviewWindow<R>) {
    if let Err(err) = window.show() {
        tracing::warn!(error = %err, label = window.label(), "failed to show note window");
    }
    if let Err(err) = window.set_focus() {
        tracing::warn!(error = %err, label = window.label(), "failed to focus note window");
    }
}

#[cfg(desktop)]
fn surface_window<R: tauri::Runtime>(window: &tauri::WebviewWindow<R>) {
    apply_theme_background(window);
    if let Err(err) = window.unminimize() {
        tracing::warn!(error = %err, label = window.label(), "failed to unminimize window");
    }
    if let Err(err) = window.show() {
        tracing::warn!(error = %err, label = window.label(), "failed to show window");
    }
    if let Err(err) = window.set_focus() {
        tracing::warn!(error = %err, label = window.label(), "failed to focus window");
    }
}

/// Show, unminimize, and focus the existing main window.
///
/// Returns whether the window exists, so macOS Dock reopen handling can create
/// a replacement after the user has closed the original window.
#[cfg(desktop)]
pub(crate) fn surface_main_window<R: tauri::Runtime>(app: &tauri::AppHandle<R>) -> bool {
    let Some(window) = app.get_webview_window(MAIN_WINDOW_LABEL) else {
        return false;
    };
    surface_window(&window);
    true
}

/// Recover the main window when macOS asks an app with no visible windows to
/// reopen (normally a Dock click).
#[cfg(target_os = "macos")]
pub(crate) fn reopen_main_window<R: tauri::Runtime>(app: &tauri::AppHandle<R>) {
    if app.state::<QuitState>().armed() {
        return;
    }
    if surface_main_window(app) {
        return;
    }

    let Some(config) = app
        .config()
        .app
        .windows
        .iter()
        .find(|config| config.label == MAIN_WINDOW_LABEL)
        .cloned()
    else {
        tracing::warn!("cannot reopen main window because its config is missing");
        return;
    };

    match WebviewWindowBuilder::from_config(app, &config).and_then(|builder| builder.build()) {
        Ok(window) => surface_window(&window),
        Err(err) => tracing::warn!(error = %err, "failed to recreate main window"),
    }
}

fn lock_registry<'a>(
    state: &'a State<'_, WindowInit>,
) -> AppResult<MutexGuard<'a, WindowRegistry>> {
    state.registry.lock().map_err(|err| {
        tracing::error!(?err, "window registry lock poisoned by an earlier panic");
        AppError::io("window registry lock poisoned")
    })
}

fn lock_creation<'a>(state: &'a State<'_, WindowInit>) -> AppResult<MutexGuard<'a, ()>> {
    state.creation.lock().map_err(|err| {
        tracing::error!(?err, "window creation lock poisoned by an earlier panic");
        AppError::io("window creation lock poisoned")
    })
}

/// The label for a note window addressing `deep_link` — content-addressed so
/// reopening the same target focuses the existing window instead of piling up
/// duplicates. Stable within a process run, which is all dedupe needs.
fn note_window_label(deep_link: &str) -> String {
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    deep_link.hash(&mut hasher);
    format!("{NOTE_WINDOW_PREFIX}{:016x}", hasher.finish())
}

impl WindowRegistry {
    /// Select and reserve the destination for an open request.
    ///
    /// Repeated calls for the same not-yet-built target intentionally receive
    /// the same `Create` label. The outer creation gate serializes planning,
    /// focus, and native construction for that label. A request may never
    /// focus its invoking window, even when that window was the target's
    /// earlier preferred destination.
    fn plan_open(
        &mut self,
        deep_link: &str,
        invoking_label: &str,
        live_labels: &HashSet<String>,
    ) -> WindowOpenPlan {
        if let Some(preferred_label) = self.preferred_destinations.get(deep_link).cloned() {
            if preferred_label != invoking_label {
                if live_labels.contains(&preferred_label) {
                    return WindowOpenPlan::Focus(preferred_label);
                }
                self.pending_bootstraps
                    .insert(preferred_label.clone(), deep_link.to_owned());
                return WindowOpenPlan::Create(preferred_label);
            }
        }

        let base_label = note_window_label(deep_link);
        let label = (1_u64..)
            .map(|sequence| {
                if sequence == 1 {
                    base_label.clone()
                } else {
                    format!("{base_label}-{sequence}")
                }
            })
            .find(|candidate| {
                candidate != invoking_label
                    && !live_labels.contains(candidate)
                    && !self.pending_bootstraps.contains_key(candidate)
                    && !self
                        .preferred_destinations
                        .values()
                        .any(|preferred| preferred == candidate)
            })
            .expect("the unbounded note-window suffix space cannot be exhausted");

        self.preferred_destinations
            .insert(deep_link.to_owned(), label.clone());
        self.pending_bootstraps
            .insert(label.clone(), deep_link.to_owned());
        WindowOpenPlan::Create(label)
    }
}

/// Surface an already-open window for this target, when one exists: show,
/// focus, and deliver the link ([`WINDOW_NAVIGATE_EVENT`]) so a window that
/// has navigated away comes back to the note that was requested. All
/// best-effort — a focus that fails must not fail the open request.
fn focus_existing(
    app: &tauri::AppHandle,
    label: &str,
    deep_link: &str,
    invoking_label: &str,
) -> bool {
    if label == invoking_label {
        return false;
    }
    let Some(existing) = app.get_webview_window(label) else {
        return false;
    };
    let _ = existing.show();
    let _ = existing.set_focus();
    let _ = app.emit_to(label, WINDOW_NAVIGATE_EVENT, deep_link);
    true
}

/// Cascade step for the next note window: successive opens from one window
/// must not stack at a single offset, covering each other exactly. Steps by
/// the number of live note windows and wraps so a pile never marches
/// off-screen.
fn cascade_offset(app: &tauri::AppHandle) -> f64 {
    let open_note_windows = app
        .webview_windows()
        .keys()
        .filter(|existing| existing.starts_with(NOTE_WINDOW_PREFIX))
        .count();
    48.0 * ((open_note_windows % 10) + 1) as f64
}

/// Open (or focus) a secondary window on a `kore://` route link.
///
/// Requires an open graph: a note window can only *adopt* the main window's
/// session, so with nothing open there is nothing to show. Async on purpose —
/// window creation from a sync command can deadlock the main thread on some
/// platforms (Tauri's own guidance).
#[tauri::command]
pub async fn open_note_window(
    deep_link: String,
    window: tauri::Window,
    app: tauri::AppHandle,
    graph: State<'_, GraphState>,
    init: State<'_, WindowInit>,
    quit: State<'_, QuitState>,
) -> AppResult<()> {
    if !deep_link.starts_with("kore://") {
        return Err(AppError::parse(format!("not a kore:// link: {deep_link}")));
    }
    let issued_generation = fs::current_graph_info(&graph)?.generation;
    // Tauri's internal label availability check and window-map insertion are
    // separate operations. Serialize the whole plan/focus/build transaction,
    // not just our registry mutation, so two webviews cannot both pass the
    // native check for the same label. `window_bootstrap` uses only the
    // registry lock and can therefore run while this guard is held.
    let _creation_guard = lock_creation(&init)?;
    // Recheck mutable app state after waiting for an earlier creation. A queued
    // request must not build into a newer graph session or active quit
    // handshake than the click that issued it.
    // Mid-quit, a new webview would never join the handshake's pending set —
    // refuse and let modifier-click callers degrade to in-window navigation.
    if quit.armed() {
        return Err(AppError::io("the app is quitting"));
    }
    fs::root_for_generation(&graph, issued_generation)?;

    let invoking_label = window.label().to_owned();
    let label = loop {
        // Take the live-window snapshot while holding the registry lock. A
        // just-built window's bootstrap needs this same lock, so the snapshot
        // and reservation are ordered with its one-shot drain: we either see
        // the live destination and focus it, or reserve the still-pending
        // bootstrap that the new window will consume.
        let plan = {
            let mut registry = lock_registry(&init)?;
            let live_labels: HashSet<String> = app.webview_windows().into_keys().collect();
            registry.plan_open(&deep_link, &invoking_label, &live_labels)
        };
        match plan {
            WindowOpenPlan::Focus(preferred_label) => {
                if focus_existing(&app, &preferred_label, &deep_link, &invoking_label) {
                    return Ok(());
                }
                // The window closed after the locked snapshot. Re-plan from a
                // fresh snapshot; the missing preferred label becomes the
                // reserved-label build path below.
            }
            WindowOpenPlan::Create(reserved_label) => break reserved_label,
        }
    };
    let cascade = cascade_offset(&app);

    // Shared by the page-load hook below and the fallback armed after the
    // build, so the window is revealed exactly once whichever gets there first.
    let revealed = Arc::new(Once::new());

    let mut builder = WebviewWindowBuilder::new(&app, &label, WebviewUrl::default())
        .title("Kore")
        .inner_size(1000.0, 650.0)
        // Paint the OS-preferred theme color at build time so the note window
        // doesn't briefly flash white before its webview loads the frontend
        // (mirrors the main window's `apply_theme_background`).
        .background_color(theme_background_color(&window))
        // Build hidden and reveal on `PageLoadEvent::Finished` so the user
        // never sees WKWebView's default white backing while HTML/CSS/JS are
        // still loading. The main window is gated the same way, from the
        // app-level `on_page_load` hook in `lib.rs`. The shared `Once` gates
        // the reveal to the first Finished only: reloads (Cmd+R, dev HMR,
        // webview crash recovery) otherwise re-run `set_focus`, stealing focus
        // back to a note window the user has moved away from. It also settles
        // the race with the fallback armed after the build, for the load that
        // never finishes at all.
        .visible(false)
        .on_page_load({
            let revealed = Arc::clone(&revealed);
            move |note_window, payload| {
                if !matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                    return;
                }
                revealed.call_once(|| reveal_note_window(&note_window));
            }
        })
        // Match the main window: HTML5 drops must reach the webview (chat and
        // editor file drops), so the native drag-drop handler stays off.
        .disable_drag_drop_handler();
    #[cfg(target_os = "macos")]
    {
        builder = builder
            .title_bar_style(tauri::TitleBarStyle::Overlay)
            .hidden_title(true);
    }
    // Cascade from the invoking window. Best-effort: a position we can't
    // read just means the OS default placement.
    if let (Ok(position), Ok(scale)) = (window.outer_position(), window.scale_factor()) {
        let position = position.to_logical::<f64>(scale);
        builder = builder.position(position.x + cascade, position.y + cascade);
    }

    let note_window = match builder.build() {
        Ok(note_window) => note_window,
        Err(err) => {
            // Be defensive if a window created outside this command claimed the
            // reserved label: surface it and preserve its one-shot bootstrap.
            if focus_existing(&app, &label, &deep_link, &invoking_label) {
                return Ok(());
            }
            // Keep the pending bootstrap for a later serialized retry, which
            // reuses this preferred reservation.
            return Err(AppError::io(format!("failed to open note window: {err}")));
        }
    };

    // The registry now routes this target here, so a webview that never
    // finishes loading would strand the note behind a permanently hidden
    // window rather than merely failing to show one.
    #[cfg(desktop)]
    {
        let note_label = note_window.label().to_owned();
        arm_reveal_fallback(&revealed, &note_label, REVEAL_FALLBACK_DELAY, move || {
            reveal_note_window(&note_window)
        });
    }
    // Mobile builds compile this command but have no hidden-window failure to
    // recover from (one fullscreen webview, revealed in `run`).
    #[cfg(not(desktop))]
    let _ = note_window;

    Ok(())
}

/// The label for a browser window on `url` — content-addressed like note
/// windows, so reopening the same page focuses the existing window.
fn browser_window_label(url: &str) -> String {
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    url.hash(&mut hasher);
    format!("{BROWSER_WINDOW_PREFIX}{:016x}", hasher.finish())
}

/// Validate a URL for the in-app browser: web pages only. Everything else —
/// `file:`, `kore:`, custom app schemes, script URIs — must go through the
/// deep-link pipeline or the OS opener with their own policies, never into a
/// live webview.
pub(crate) fn parse_browser_url(url: &str) -> AppResult<tauri::Url> {
    let parsed =
        tauri::Url::parse(url).map_err(|err| AppError::parse(format!("not a valid URL: {err}")))?;
    match parsed.scheme() {
        "http" | "https" => Ok(parsed),
        other => Err(AppError::parse(format!(
            "the in-app browser only opens http(s) pages, not {other}:"
        ))),
    }
}

/// Open (or focus) the in-app browser window on an external web page.
///
/// The page loads in its own webview window with no IPC exposure: the
/// `browser-*` label is granted by no capability file, and Tauri never
/// injects the invoke bridge into remote URLs. Content-addressed labels
/// dedupe repeat opens of the same page; a distinct page always gets a fresh
/// window. Async for the same reason as `open_note_window` — window creation
/// from a sync command can deadlock the main thread.
#[tauri::command]
pub async fn open_browser_window(
    url: String,
    window: tauri::Window,
    app: tauri::AppHandle,
) -> AppResult<()> {
    let parsed = parse_browser_url(&url)?;
    // Mobile has one fullscreen webview: a second window would cover the app
    // with no way back. Refuse, so the caller falls back to the OS opener.
    if cfg!(mobile) {
        return Err(AppError::unknown("browser windows are desktop-only"));
    }
    let label = browser_window_label(parsed.as_str());
    if let Some(existing) = app.get_webview_window(&label) {
        let _ = existing.show();
        let _ = existing.set_focus();
        return Ok(());
    }

    let title = parsed.host_str().unwrap_or("Browser").to_owned();
    let mut builder = WebviewWindowBuilder::new(&app, &label, WebviewUrl::External(parsed))
        .title(title)
        .inner_size(1100.0, 780.0)
        // Match the app theme until the page paints, instead of a white flash.
        .background_color(theme_background_color(&window));
    // Cascade from the invoking window; best-effort like note windows.
    if let (Ok(position), Ok(scale)) = (window.outer_position(), window.scale_factor()) {
        let position = position.to_logical::<f64>(scale);
        builder = builder.position(position.x + 56.0, position.y + 56.0);
    }

    if let Err(err) = builder.build() {
        // Lost a race against an identical open: the label now exists, so
        // surface that window instead of failing the click.
        if let Some(existing) = app.get_webview_window(&label) {
            let _ = existing.show();
            let _ = existing.set_focus();
            return Ok(());
        }
        return Err(AppError::io(format!(
            "failed to open browser window: {err}"
        )));
    }
    Ok(())
}

/// Close every note window and wait (bounded) for them to be gone.
///
/// The graph provider calls this **before** any generation bump (graph
/// switch or delete): note windows adopted the session being replaced, and
/// each `close()` runs the child's close-requested flush against the
/// still-valid generation — bumping first would reject their last saves as
/// stale. A destroyed webview implies its flush completed (close-requested
/// defers destruction until the handler resolves), so "all gone" is the
/// safe-to-bump signal. Best-effort past the deadline: a wedged child must
/// not block the switch forever — it dies with the old session either way.
#[tauri::command]
pub async fn close_note_windows(app: tauri::AppHandle) -> AppResult<()> {
    let note_windows = |app: &tauri::AppHandle| -> Vec<tauri::WebviewWindow> {
        app.webview_windows()
            .into_iter()
            .filter(|(label, _)| label.starts_with(NOTE_WINDOW_PREFIX))
            .map(|(_, window)| window)
            .collect()
    };
    let open = note_windows(&app);
    if open.is_empty() {
        return Ok(());
    }
    for window in open {
        let _ = window.close();
    }
    for _ in 0..40 {
        if note_windows(&app).is_empty() {
            return Ok(());
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    tracing::warn!("note windows still open after the close deadline; proceeding");
    Ok(())
}

/// What a secondary window needs to boot: the open graph's identity (both
/// session generations, unbumped) and the deep link it was created to show.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WindowBootstrap {
    pub graph: GraphInfo,
    /// The open index session's generation, or null when the main window's
    /// index failed to open (the note window then boots without index reads).
    pub index_generation: Option<u64>,
    /// The `kore://` link this window was opened for — one-shot, absent on
    /// a reload (the router simply stays where the reloaded window was).
    pub initial_deep_link: Option<String>,
}

/// Adopt the open graph for a secondary window: a pure read of the current
/// graph + index sessions plus the one-shot initial deep link stored by
/// [`open_note_window`]. Errors when no graph is open — only reachable by
/// racing a graph switch, and the window shows an error rather than a
/// chooser (choosing from a note window would re-root every other window).
#[tauri::command]
pub fn window_bootstrap(
    window: tauri::Window,
    graph: State<GraphState>,
    index: State<IndexState>,
    init: State<WindowInit>,
) -> AppResult<WindowBootstrap> {
    let graph = fs::current_graph_info(&graph)?;
    let index_generation = db::current_generation(&index)?;
    let initial_deep_link = lock_registry(&init)?
        .pending_bootstraps
        .remove(window.label());
    Ok(WindowBootstrap {
        graph,
        index_generation,
        initial_deep_link,
    })
}

/// The system-wide binding that raises the Quick Entry window on a fresh install.
#[cfg(desktop)]
const DEFAULT_QUICK_CAPTURE_BINDING: &str = "Mod-Shift-Slash";

#[cfg(desktop)]
static QUICK_CAPTURE_REGISTRATION: OnceLock<Mutex<Option<String>>> = OnceLock::new();

/// Whether the user left global quick capture on. Missing or invalid values
/// follow the frontend schema's `.catch(true)`.
#[cfg(desktop)]
fn quick_capture_enabled(settings: &crate::settings::SettingsDoc) -> bool {
    !matches!(
        settings.get("quickCaptureEnabled"),
        Some(serde_json::Value::Bool(false))
    )
}

/// Translate Kore's portable keybinding form into the native plugin's syntax.
#[cfg(desktop)]
fn global_shortcut_for_binding(binding: &str) -> Option<String> {
    let parts = binding.split('-').collect::<Vec<_>>();
    if parts.len() < 2
        || !parts[..parts.len() - 1]
            .iter()
            .any(|part| matches!(*part, "Mod" | "Ctrl" | "Alt"))
    {
        return None;
    }

    let native = parts
        .into_iter()
        .map(|part| match part {
            "Mod" => "CommandOrControl",
            other => other,
        })
        .collect::<Vec<_>>()
        .join("+");
    native
        .parse::<tauri_plugin_global_shortcut::Shortcut>()
        .ok()?;
    Some(native)
}

#[cfg(desktop)]
fn quick_capture_shortcut(settings: &crate::settings::SettingsDoc) -> String {
    settings
        .get("quickCaptureShortcut")
        .and_then(serde_json::Value::as_str)
        .and_then(global_shortcut_for_binding)
        .unwrap_or_else(|| {
            global_shortcut_for_binding(DEFAULT_QUICK_CAPTURE_BINDING)
                .expect("the built-in Quick Entry shortcut must be valid")
        })
}

/// Register or drop the system-wide shortcut to match the saved setting.
/// Best-effort: a binding another app already owns is a warning, not a crash.
#[cfg(desktop)]
pub(crate) fn sync_quick_capture_shortcut<R: tauri::Runtime>(
    app: &tauri::AppHandle<R>,
    settings: &crate::settings::SettingsDoc,
) {
    use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};

    let manager = app.global_shortcut();
    let desired = quick_capture_enabled(settings).then(|| quick_capture_shortcut(settings));
    let registration = QUICK_CAPTURE_REGISTRATION.get_or_init(|| Mutex::new(None));
    let mut current = registration
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());

    if current.as_ref() == desired.as_ref()
        && match desired.as_ref() {
            Some(shortcut) => manager.is_registered(shortcut.as_str()),
            None => true,
        }
    {
        return;
    }

    if let Some(registered) = current.as_ref() {
        if manager.is_registered(registered.as_str()) {
            if let Err(err) = manager.unregister(registered.as_str()) {
                tracing::warn!(error = %err, "failed to unregister Quick Entry shortcut");
                return;
            }
        }
        *current = None;
    }

    if let Some(shortcut) = desired {
        if let Err(err) = manager.on_shortcut(shortcut.as_str(), |app, _, event| {
            if event.state != ShortcutState::Pressed {
                return;
            }
            let handle = app.clone();
            tauri::async_runtime::spawn(async move {
                if let Err(err) = raise_quick_capture(handle).await {
                    tracing::warn!(error = ?err, "quick capture failed");
                }
            });
        }) {
            tracing::warn!(shortcut, error = %err, "global Quick Entry shortcut unavailable");
        } else {
            *current = Some(shortcut);
        }
    }
}

/// Raise (or toggle) the always-on-top capture bar. Desktop-only; mobile has
/// no second window and no global shortcut.
#[tauri::command]
pub async fn quick_capture_show(app: tauri::AppHandle) -> AppResult<()> {
    #[cfg(not(desktop))]
    {
        let _ = app;
        Err(AppError::io("quick capture is desktop-only"))
    }
    #[cfg(desktop)]
    raise_quick_capture(app).await
}

/// Hide the capture bar if it exists. Idempotent.
#[tauri::command]
pub fn quick_capture_hide(app: tauri::AppHandle) -> AppResult<()> {
    if let Some(window) = app.get_webview_window(QUICK_CAPTURE_LABEL) {
        window
            .hide()
            .map_err(|err| AppError::io(format!("failed to hide quick capture: {err}")))?;
    }
    Ok(())
}

#[cfg(desktop)]
async fn raise_quick_capture<R: tauri::Runtime>(app: tauri::AppHandle<R>) -> AppResult<()> {
    if let Some(window) = app.get_webview_window(QUICK_CAPTURE_LABEL) {
        match window.is_visible() {
            Ok(true) => {
                let _ = window.hide();
                return Ok(());
            }
            _ => {
                window
                    .show()
                    .map_err(|err| AppError::io(format!("failed to show quick capture: {err}")))?;
                let _ = window.set_focus();
                return Ok(());
            }
        }
    }
    create_quick_capture_window(&app)
}

#[cfg(desktop)]
fn create_quick_capture_window<R: tauri::Runtime>(app: &tauri::AppHandle<R>) -> AppResult<()> {
    let quit = app.state::<QuitState>();
    if quit.armed() {
        return Err(AppError::io("the app is quitting"));
    }

    let revealed = Arc::new(Once::new());

    let builder = WebviewWindowBuilder::new(app, QUICK_CAPTURE_LABEL, WebviewUrl::default())
        .title("Quick Entry")
        .inner_size(520.0, 152.0)
        .resizable(false)
        .decorations(false)
        .transparent(true)
        .shadow(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .visible(false)
        .center()
        .background_color(tauri::webview::Color(0, 0, 0, 0))
        .on_page_load({
            let revealed = Arc::clone(&revealed);
            move |window, payload| {
                if !matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                    return;
                }
                revealed.call_once(|| {
                    let _ = window.show();
                    let _ = window.set_focus();
                });
            }
        })
        .disable_drag_drop_handler();

    let window = builder
        .build()
        .map_err(|err| AppError::io(format!("failed to open quick capture: {err}")))?;

    let label = window.label().to_owned();
    arm_reveal_fallback(&revealed, &label, REVEAL_FALLBACK_DELAY, move || {
        let _ = window.show();
        let _ = window.set_focus();
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(desktop)]
    #[test]
    fn quick_capture_binding_translates_only_supported_global_shortcuts() {
        assert_eq!(
            global_shortcut_for_binding("Mod-Shift-Slash").as_deref(),
            Some("CommandOrControl+Shift+Slash")
        );
        assert_eq!(
            global_shortcut_for_binding("Mod-Alt-K").as_deref(),
            Some("CommandOrControl+Alt+K")
        );
        assert_eq!(global_shortcut_for_binding("Shift-K"), None);
        assert_eq!(global_shortcut_for_binding("Mod-NotAKey"), None);
    }

    /// Read `--surface-app` out of one scope of the design-system token sheet.
    ///
    /// Stops at the scope's closing brace so `.reflect-space` — which declares
    /// the same custom property — can't be misread as `.dark`, and trims the
    /// value so both the aligned and the `oxfmt`-collapsed spellings parse.
    #[cfg(desktop)]
    fn surface_app_token(css: &str, scope: &str) -> tauri::webview::Color {
        let block = css
            .split_once(&format!("{scope} {{"))
            .unwrap_or_else(|| panic!("`{scope}` scope missing from colors.css"))
            .1
            .split_once('}')
            .unwrap_or_else(|| panic!("`{scope}` scope is unterminated"))
            .0;
        let value = block
            .split_once("--surface-app:")
            .unwrap_or_else(|| panic!("`--surface-app` missing from the `{scope}` scope"))
            .1
            .split(';')
            .next()
            .expect("split yields at least one element")
            .trim();
        let hex = value.strip_prefix('#').unwrap_or_else(|| {
            panic!("`--surface-app` in `{scope}` is not a hex literal: {value}")
        });
        assert_eq!(
            hex.len(),
            6,
            "`--surface-app` in `{scope}` is not a 6-digit hex literal: {value}"
        );
        let rgb = u32::from_str_radix(hex, 16)
            .unwrap_or_else(|err| panic!("`--surface-app` in `{scope}` is not hex: {err}"));
        tauri::webview::Color((rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8, 255)
    }

    /// The native window background is seeded before the webview paints, so a
    /// value that drifts from `--surface-app` reintroduces exactly the flash
    /// this seeding exists to prevent — one shade briefly showing through
    /// before the frontend's own background lands. The constants can't be
    /// derived from the stylesheet at build time, so assert they agree.
    #[cfg(desktop)]
    #[test]
    fn native_background_matches_the_surface_app_token() {
        let css = include_str!("../../../../design-system/tokens/colors.css");
        assert_eq!(surface_app_token(css, ":root"), SURFACE_APP_LIGHT);
        assert_eq!(surface_app_token(css, ".dark"), SURFACE_APP_DARK);
    }

    #[cfg(desktop)]
    #[test]
    fn restart_state_restores_geometry_but_never_visibility() {
        use tauri_plugin_window_state::StateFlags;

        let flags = restorable_window_state_flags();
        for geometry_flag in [
            StateFlags::SIZE,
            StateFlags::POSITION,
            StateFlags::MAXIMIZED,
            StateFlags::DECORATIONS,
            StateFlags::FULLSCREEN,
        ] {
            assert!(flags.contains(geometry_flag));
        }
        assert!(!flags.contains(StateFlags::VISIBLE));
    }

    #[cfg(desktop)]
    #[test]
    fn surfacing_main_window_distinguishes_missing_and_existing_windows() {
        let app = tauri::test::mock_builder()
            .build(tauri::test::mock_context(tauri::test::noop_assets()))
            .expect("mock app");
        assert!(!surface_main_window(app.handle()));

        let _main = WebviewWindowBuilder::new(&app, MAIN_WINDOW_LABEL, WebviewUrl::default())
            .visible(false)
            .build()
            .expect("main window");
        assert!(surface_main_window(app.handle()));
    }

    #[test]
    fn browser_urls_are_limited_to_web_pages() {
        assert!(parse_browser_url("https://example.com/docs").is_ok());
        assert!(parse_browser_url("http://localhost:3000").is_ok());
        for blocked in [
            "file:///etc/passwd",
            "kore://note/notes/a.md",
            "javascript:alert(1)",
            "data:text/html,<script>alert(1)</script>",
            "not a url",
        ] {
            assert!(
                parse_browser_url(blocked).is_err(),
                "{blocked} must be refused"
            );
        }
    }

    #[test]
    fn browser_labels_are_stable_per_url_and_never_note_labels() {
        let a1 = browser_window_label("https://example.com/");
        let a2 = browser_window_label("https://example.com/");
        let b = browser_window_label("https://example.org/");
        assert_eq!(a1, a2);
        assert_ne!(a1, b);
        assert!(a1.starts_with(BROWSER_WINDOW_PREFIX));
        assert!(!a1.starts_with(NOTE_WINDOW_PREFIX));
    }

    #[test]
    fn labels_are_stable_per_target_and_distinct_across_targets() {
        let a1 = note_window_label("kore://note/notes/a.md");
        let a2 = note_window_label("kore://note/notes/a.md");
        let b = note_window_label("kore://note/notes/b.md");
        assert_eq!(a1, a2);
        assert_ne!(a1, b);
        assert!(a1.starts_with(NOTE_WINDOW_PREFIX));
    }

    #[test]
    fn invoking_window_is_replaced_as_the_preferred_target_destination() {
        let deep_link = "kore://note/notes/a.md";
        let mut registry = WindowRegistry::default();
        let mut live_labels = HashSet::from([MAIN_WINDOW_LABEL.to_owned()]);

        let WindowOpenPlan::Create(original_label) =
            registry.plan_open(deep_link, MAIN_WINDOW_LABEL, &live_labels)
        else {
            panic!("first open should create a note window");
        };
        registry.pending_bootstraps.remove(&original_label);
        live_labels.insert(original_label.clone());

        let WindowOpenPlan::Create(replacement_label) =
            registry.plan_open(deep_link, &original_label, &live_labels)
        else {
            panic!("opening from the preferred window should create a replacement");
        };
        assert_ne!(replacement_label, original_label);
        assert!(replacement_label.starts_with(&format!("{original_label}-")));

        registry.pending_bootstraps.remove(&replacement_label);
        live_labels.insert(replacement_label.clone());
        assert_eq!(
            registry.plan_open(deep_link, MAIN_WINDOW_LABEL, &live_labels),
            WindowOpenPlan::Focus(replacement_label)
        );
    }

    #[test]
    fn repeated_same_target_creations_share_the_reserved_label() {
        let deep_link = "kore://note/notes/a.md";
        let mut registry = WindowRegistry::default();
        let live_labels = HashSet::from([MAIN_WINDOW_LABEL.to_owned()]);

        let first_plan = registry.plan_open(deep_link, MAIN_WINDOW_LABEL, &live_labels);
        let repeated_plan = registry.plan_open(deep_link, MAIN_WINDOW_LABEL, &live_labels);

        assert_eq!(repeated_plan, first_plan);
        assert!(matches!(first_plan, WindowOpenPlan::Create(_)));
    }

    #[test]
    fn bootstrap_registry_is_independent_from_creation_gate() {
        let init = WindowInit::default();
        let _creation_guard = init.creation.lock().expect("creation gate");
        let _registry_guard = init
            .registry
            .try_lock()
            .expect("bootstrap registry should remain available");
    }
}

//! The local embedding runtime (Plan 09): the `kore-embed` model
//! (EmbeddingGemma on llama.cpp) in-process, off the UI thread. The model
//! (~330MB) is downloaded on demand into app data — never bundled — and every
//! failure degrades to a reported "unavailable" state (the same recoverable
//! contract as sqlite-vec): semantic search is strictly additive, so nothing
//! here may ever take the app down.
//!
//! The loaded model is not free to keep around — its weights stay resident
//! for as long as it is held — so it does not stay loaded forever. After
//! [`IDLE_UNLOAD_AFTER`] without an embed call the runtime releases it and
//! reports `unloaded`; the next semantic query reloads it from the local
//! file inside `embed_texts`. That state is deliberately distinct from
//! `uninitialized`: a never-loaded runtime may still need the download, which
//! only the explicit opt-in is allowed to start, while an unloaded one is a
//! pure file read.
//!
//! A loaded model also holds scratch memory sized for its longest input
//! ([`Model::trim`]). It keeps that through a burst of embeds and gives it
//! back after [`TRIM_AFTER_QUIET`] without one.

#[cfg(any(target_os = "macos", target_os = "ios"))]
use std::ffi::{c_int, c_uint};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use kore_embed::{Model, MODEL_ID, MODEL_SIZE};
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Manager, State};

use crate::embed_batch;
use crate::error::{AppError, AppResult};

// The runtime's vectors must fit the index's `embedding_vectors` column.
const _: () = assert!(kore_embed::DIMS == kore_index_schema::EMBEDDING_DIMS);

/// Which side of a search a text is on: the model embeds queries and note
/// chunks with different prompts.
#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum EmbedPurpose {
    Query,
    Document,
}

/// Byte counts for an active model download. Absent until the download
/// starts (cache probing, or a cached model that skips downloading); after
/// the last byte it stays at 100% through the model-load phase.
#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ByteProgress {
    pub downloaded: u64,
    pub total: u64,
}

#[derive(Clone, Serialize)]
#[serde(
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    tag = "status"
)]
pub enum EmbedStatus {
    /// No model loaded yet; `embed_ensure` will download/load it.
    Uninitialized,
    /// Download/load in progress (first run downloads ~330MB). The runtime
    /// keeps the latest byte counts, so polls and `embed:status` events
    /// report the same progress.
    Loading {
        #[serde(skip_serializing_if = "Option::is_none")]
        progress: Option<ByteProgress>,
    },
    /// `embed_texts` is ready; `model` is recorded per vector (rebuild key).
    Ready { model: String },
    /// Loaded earlier and released after idling. Semantic search is still
    /// available: the next query reloads the model from the local cache.
    Unloaded { model: String },
    /// Load failed; semantic search is unavailable (lexical still works).
    Failed { message: String },
}

#[derive(Default)]
enum Runtime {
    #[default]
    Uninitialized,
    Loading {
        progress: Option<ByteProgress>,
    },
    // `embed` takes `&mut self`, so the model sits behind its own Mutex —
    // embed calls serialize, which the request queue does anyway.
    Ready(Arc<Mutex<Model>>),
    /// Released after idling — see the module docs.
    Unloaded,
    Failed(String),
}

/// Idle time after which the loaded model is released.
const IDLE_UNLOAD_AFTER: Duration = Duration::from_secs(15 * 60);

/// Quiet time after which the model gives back what its last embeds grew
/// ([`Model::trim`]): hundreds of MiB after a backfill. Long enough that a
/// backfill, or a writing session that embeds at every pause, allocates that
/// memory once instead of at every embed.
const TRIM_AFTER_QUIET: Duration = Duration::from_secs(30);

/// How often the idle watchdog re-checks. Coarse on purpose: releasing a
/// minute late costs nothing, and a busy timer would.
const IDLE_CHECK_EVERY: Duration = Duration::from_secs(60);

/// Process-wide embedding runtime state.
#[derive(Default)]
pub struct EmbedState {
    runtime: Mutex<Runtime>,
    requests: embed_batch::RequestQueue,
    loaded: tokio::sync::Notify,
    /// When the model was last loaded or used — the idle clock's zero.
    last_used: Mutex<Option<Instant>>,
    /// Whether the idle watchdog thread is already running.
    idle_watchdog: AtomicBool,
}

impl EmbedState {
    /// Restart the idle clock. Called around every embed and after a load.
    fn touch(&self) {
        if let Ok(mut stamp) = self.last_used.lock() {
            *stamp = Some(Instant::now());
        }
    }

    /// How long ago the model was last loaded or used.
    fn idle_for(&self) -> Option<Duration> {
        let stamp = *self.last_used.lock().ok()?;
        Some(stamp?.elapsed())
    }
}

fn lock_state<'a>(
    state: &'a State<'a, EmbedState>,
) -> AppResult<std::sync::MutexGuard<'a, Runtime>> {
    state.runtime.lock().map_err(|err| {
        tracing::error!(?err, "embed state lock poisoned by an earlier panic");
        AppError::io("embed state lock poisoned")
    })
}

fn status_of(runtime: &Runtime) -> EmbedStatus {
    match runtime {
        Runtime::Uninitialized => EmbedStatus::Uninitialized,
        Runtime::Loading { progress } => EmbedStatus::Loading {
            progress: *progress,
        },
        Runtime::Ready(_) => EmbedStatus::Ready {
            model: MODEL_ID.to_string(),
        },
        Runtime::Unloaded => EmbedStatus::Unloaded {
            model: MODEL_ID.to_string(),
        },
        Runtime::Failed(message) => EmbedStatus::Failed {
            message: message.clone(),
        },
    }
}

fn emit_status(app: &AppHandle, status: &EmbedStatus) {
    let _ = app.emit("embed:status", status);
}

/// Record download progress on the runtime state, so an `embed_status` poll
/// (e.g. a UI surface mounted mid-download) reports the same bytes as the
/// `embed:status` events. Only an in-flight load is updated — by the time a
/// stale progress callback could land, the state owns a terminal status.
fn store_progress(app: &AppHandle, progress: ByteProgress) {
    let state = app.state::<EmbedState>();
    let Ok(mut runtime) = state.runtime.lock() else {
        return;
    };
    if matches!(*runtime, Runtime::Loading { .. }) {
        *runtime = Runtime::Loading {
            progress: Some(progress),
        };
    }
}

/// How many newly-downloaded bytes accumulate between progress events — about
/// three hundred events for the full model, comfortably few for the IPC
/// channel yet smooth enough for a progress bar.
const PROGRESS_EMIT_STEP: u64 = 1024 * 1024;

/// Byte progress of the model download, surfaced as `embed:status` events.
struct DownloadProgress {
    app: AppHandle,
    emitted: Option<u64>,
}

impl DownloadProgress {
    fn report(&mut self, downloaded: u64) {
        let due = self.emitted.is_none_or(|emitted| {
            downloaded.saturating_sub(emitted) >= PROGRESS_EMIT_STEP || downloaded >= MODEL_SIZE
        });
        if !due {
            return;
        }
        self.emitted = Some(downloaded);
        let progress = ByteProgress {
            downloaded,
            total: MODEL_SIZE,
        };
        store_progress(&self.app, progress);
        emit_status(
            &self.app,
            &EmbedStatus::Loading {
                progress: Some(progress),
            },
        );
    }
}

/// The QoS interface from `<pthread/qos.h>` and `<sys/qos.h>`
/// (macOS 10.10 / iOS 8.0), not bound by the `libc` crate yet.
/// `QOS_CLASS_UTILITY` is the class for progress the user is not waiting on,
/// which gives the scheduler a background-work hint, not core affinity.
#[cfg(any(target_os = "macos", target_os = "ios"))]
const QOS_CLASS_UTILITY: c_uint = 0x11;
#[cfg(any(target_os = "macos", target_os = "ios"))]
const QOS_CLASS_UNSPECIFIED: c_uint = 0x00;

#[cfg(any(target_os = "macos", target_os = "ios"))]
extern "C" {
    fn qos_class_self() -> c_uint;
    fn pthread_set_qos_class_self_np(qos_class: c_uint, relative_priority: c_int) -> c_int;
}

/// The current thread demoted to `utility` QoS until dropped.
///
/// Engaging before model load also gives newly created pool threads the
/// background scheduling context. Core placement remains an OS decision.
///
/// Restoring on drop matters for the same reason it does in `fs::io`: the
/// async runtime's blocking pool reuses threads, and a leaked demotion would
/// slow every later command that happened to land on this one.
#[cfg(any(target_os = "macos", target_os = "ios"))]
pub(crate) struct BackgroundQos {
    previous: c_uint,
}

#[cfg(any(target_os = "macos", target_os = "ios"))]
impl BackgroundQos {
    /// Demote the current thread; `None` when the kernel refuses (a thread
    /// carrying a QoS override cannot set its own class). Callers proceed
    /// undemoted then — the work still runs, just at the thread's own class.
    pub(crate) fn engage() -> Option<Self> {
        let previous = unsafe { qos_class_self() };
        if previous == QOS_CLASS_UNSPECIFIED {
            return None;
        }
        let set = unsafe { pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0) };
        (set == 0).then_some(Self { previous })
    }
}

#[cfg(any(target_os = "macos", target_os = "ios"))]
impl Drop for BackgroundQos {
    fn drop(&mut self) {
        unsafe {
            pthread_set_qos_class_self_np(self.previous, 0);
        }
    }
}

/// No thread QoS off Apple platforms; the guard is a no-op.
#[cfg(not(any(target_os = "macos", target_os = "ios")))]
pub(crate) struct BackgroundQos;

#[cfg(not(any(target_os = "macos", target_os = "ios")))]
impl BackgroundQos {
    pub(crate) fn engage() -> Option<Self> {
        Some(Self)
    }
}

/// Current runtime status (poll on startup; live changes arrive on
/// `embed:status` events).
#[tauri::command]
pub fn embed_status(state: State<EmbedState>) -> AppResult<EmbedStatus> {
    Ok(status_of(&*lock_state(&state)?))
}

/// Ensure the model is loaded, downloading it on first use. Idempotent: a
/// concurrent call while loading returns immediately (the event stream carries
/// the outcome). Runs the load on a blocking thread — model init is seconds
/// even when cached, and the first run downloads.
#[tauri::command]
pub async fn embed_ensure(app: AppHandle, state: State<'_, EmbedState>) -> AppResult<EmbedStatus> {
    load_model(&app, &state).await
}

/// Where the model file lives: `models/` in the app's data dir.
fn models_dir(app: &AppHandle) -> AppResult<std::path::PathBuf> {
    Ok(app
        .path()
        .app_data_dir()
        .map_err(|err| AppError::io(format!("no app data dir: {err}")))?
        .join("models"))
}

/// Whether the whole model file is on disk, so a load reads it instead of
/// downloading ~330MB.
#[tauri::command]
pub fn embed_model_downloaded(app: AppHandle) -> AppResult<bool> {
    Ok(kore_embed::model_downloaded(&models_dir(&app)?))
}

/// The model is downloaded again on demand, so an iPhone must not carry its
/// ~330MB in iCloud backups.
#[cfg(target_os = "ios")]
fn keep_out_of_backups(models_dir: &std::path::Path) {
    match std::fs::create_dir_all(models_dir) {
        Ok(()) => crate::fs::mark_dir_local_only(models_dir),
        Err(err) => tracing::warn!(%err, "could not create the models directory"),
    }
}

#[cfg(not(target_os = "ios"))]
fn keep_out_of_backups(_models_dir: &std::path::Path) {}

/// The load itself, shared by the explicit `embed_ensure` and the transparent
/// reload in `embed_texts`. Idempotent, and safe to race: a concurrent call
/// while loading returns the in-flight status.
async fn load_model(app: &AppHandle, state: &State<'_, EmbedState>) -> AppResult<EmbedStatus> {
    // Resolve the models dir BEFORE flipping to Loading: it's the only step
    // here that may fail without a guaranteed state transition afterwards.
    let models_dir = models_dir(app)?;
    keep_out_of_backups(&models_dir);

    {
        let mut runtime = lock_state(state)?;
        match &*runtime {
            Runtime::Ready(_) | Runtime::Loading { .. } => return Ok(status_of(&runtime)),
            Runtime::Uninitialized | Runtime::Failed(_) | Runtime::Unloaded => {
                *runtime = Runtime::Loading { progress: None };
            }
        }
    }
    emit_status(app, &EmbedStatus::Loading { progress: None });

    // From here every path — success, load failure, even a panicked blocking
    // task — must land the state in Ready or Failed: an early `?` would wedge
    // the runtime in Loading forever (later ensures return early on Loading).
    let loaded = fetch_and_load(app, models_dir).await;

    let status = {
        let mut runtime = lock_state(state)?;
        *runtime = match loaded {
            Ok(model) => Runtime::Ready(Arc::new(Mutex::new(model))),
            Err(message) => {
                tracing::error!(message, "embedding model load failed");
                Runtime::Failed(message)
            }
        };
        status_of(&runtime)
    };
    if matches!(status, EmbedStatus::Ready { .. }) {
        // The idle clock starts at the load: a model loaded and never used is
        // exactly the case worth releasing.
        state.touch();
        arm_idle_watchdog(app);
    }
    emit_status(app, &status);
    state.loaded.notify_waiters();
    Ok(status)
}

/// Download the model unless it is already on disk, then load it at
/// background QoS on a blocking thread.
async fn fetch_and_load(app: &AppHandle, models_dir: std::path::PathBuf) -> Result<Model, String> {
    if !kore_embed::supported() {
        return Err("semantic search is not supported on this Mac".to_string());
    }
    let mut progress = DownloadProgress {
        app: app.clone(),
        emitted: None,
    };
    let path =
        kore_embed::download_model(&models_dir, |downloaded| progress.report(downloaded)).await?;
    match tauri::async_runtime::spawn_blocking(move || {
        let _qos = BackgroundQos::engage();
        let model = Model::load(&path)?;
        // The replaced MiniLM cache and older model files only cost disk.
        kore_embed::remove_other_models(&models_dir, &path);
        Ok(model)
    })
    .await
    {
        Ok(result) => result,
        Err(err) => Err(format!("embedding load task panicked: {err}")),
    }
}

/// Start the watchdog that releases an idle model, and before that what a
/// quiet one grew, unless one is running.
///
/// One thread per load, not one for the app's life: it exits as soon as it
/// releases the model (or finds the runtime gone), and the next load arms a
/// fresh one.
fn arm_idle_watchdog(app: &AppHandle) {
    if app
        .state::<EmbedState>()
        .idle_watchdog
        .swap(true, Ordering::SeqCst)
    {
        return;
    }
    let app = app.clone();
    std::thread::spawn(move || loop {
        std::thread::sleep(IDLE_CHECK_EVERY);
        let state = app.state::<EmbedState>();
        match unload_if_idle(&state, IDLE_UNLOAD_AFTER, || {
            emit_status(
                &app,
                &EmbedStatus::Unloaded {
                    model: MODEL_ID.to_string(),
                },
            );
        }) {
            IdleCheck::Waiting => trim_if_quiet(&state),
            IdleCheck::Released => {
                tracing::info!("released the idle embedding model");
                return;
            }
            IdleCheck::Gone => return,
        }
    });
}

/// What one watchdog tick concluded.
#[derive(Debug, PartialEq)]
enum IdleCheck {
    /// Still loaded and still in use (or in use recently).
    Waiting,
    /// The model was released; the runtime now reports `unloaded`.
    Released,
    /// Nothing left to watch — the runtime is no longer `Ready`.
    Gone,
}

/// Release the model if nothing has embedded with it for `idle_after`.
fn unload_if_idle(
    state: &EmbedState,
    idle_after: Duration,
    on_release: impl FnOnce(),
) -> IdleCheck {
    let Ok(mut runtime) = state.runtime.lock() else {
        state.idle_watchdog.store(false, Ordering::SeqCst);
        return IdleCheck::Gone;
    };
    let Runtime::Ready(model) = &*runtime else {
        state.idle_watchdog.store(false, Ordering::SeqCst);
        return IdleCheck::Gone;
    };
    // An in-flight `embed_texts` holds its own clone of the model. Releasing
    // the state under it would be harmless (the Arc keeps the session alive
    // until that call returns) but it would report `unloaded` for a runtime
    // that is very much in use.
    if Arc::strong_count(model) > 1 {
        return IdleCheck::Waiting;
    }
    match state.idle_for() {
        Some(elapsed) if elapsed >= idle_after => {
            *runtime = Runtime::Unloaded;
            // Publish and disarm before another request can start reloading.
            // Otherwise the old watchdog can overwrite the new one's flag
            // or emit an obsolete Unloaded event after Loading/Ready.
            state.idle_watchdog.store(false, Ordering::SeqCst);
            on_release();
            IdleCheck::Released
        }
        _ => IdleCheck::Waiting,
    }
}

/// Give back what the last embeds grew once embedding has been quiet for
/// [`TRIM_AFTER_QUIET`]; the model stays loaded.
fn trim_if_quiet(state: &EmbedState) {
    if state.idle_for().is_none_or(|idle| idle < TRIM_AFTER_QUIET) {
        return;
    }
    // Cloned out, so the runtime lock is not held while the context is
    // rebuilt: `embed_status` takes that lock on the main thread.
    let model = {
        let Ok(runtime) = state.runtime.lock() else {
            return;
        };
        let Runtime::Ready(model) = &*runtime else {
            return;
        };
        Arc::clone(model)
    };
    // An embed that started meanwhile holds the model. It restarts the quiet
    // clock on its way out, so a later tick looks again.
    let Ok(mut model) = model.try_lock() else {
        return;
    };
    if let Some(tokens) = model.trim() {
        tracing::info!(tokens, "released the embedding context's output buffer");
    }
}

/// Release a loaded model now, as the idle watchdog would: the runtime
/// reports `unloaded` and the next embed reloads it from the local file. An
/// embed in flight keeps the model until it returns, so the release is then
/// skipped. The iPhone calls this when the app leaves the screen: iOS lets no
/// background app use the GPU, and one holding less memory is killed later.
/// Async so freeing the weights never runs on the main thread.
#[tauri::command]
pub async fn embed_release(app: AppHandle, state: State<'_, EmbedState>) -> AppResult<()> {
    let released = unload_if_idle(&state, Duration::ZERO, || {
        emit_status(
            &app,
            &EmbedStatus::Unloaded {
                model: MODEL_ID.to_string(),
            },
        );
    });
    if released == IdleCheck::Released {
        tracing::info!("released the embedding model");
    }
    Ok(())
}

/// Await a concurrent load or reload a model released after idling.
///
/// Errors for a runtime that was never loaded: an embed call must not be able
/// to start the ~330MB first download, which belongs to the explicit opt-in
/// (callers gate on `embed_status`/`embed_ensure`).
async fn ready_model(
    app: &AppHandle,
    state: &State<'_, EmbedState>,
) -> AppResult<Arc<Mutex<Model>>> {
    loop {
        let notification = state.loaded.notified();
        tokio::pin!(notification);
        notification.as_mut().enable(); // register before checking for a concurrent completion
        let reload = {
            let runtime = lock_state(state)?;
            match &*runtime {
                Runtime::Ready(model) => return Ok(Arc::clone(model)),
                Runtime::Unloaded => true,
                Runtime::Loading { .. } => false,
                Runtime::Failed(message) => return Err(AppError::io(message.clone())),
                Runtime::Uninitialized => {
                    return Err(AppError::io("embedding model is not loaded"))
                }
            }
        };
        if reload {
            load_model(app, state).await?;
        } else {
            notification.await;
        }
    }
}

/// Embed a batch of texts → unit vectors of [`kore_embed::DIMS`], off the UI
/// thread. `purpose` picks the model's query or document prompt.
///
/// A model released after idling reloads here first — a pure read of the
/// local file, so the only cost is the load itself.
#[tauri::command]
pub async fn embed_texts(
    app: AppHandle,
    texts: Vec<String>,
    purpose: EmbedPurpose,
    state: State<'_, EmbedState>,
) -> AppResult<Vec<Vec<f32>>> {
    embed_batch::validate(&texts)?;
    if texts.is_empty() {
        return Ok(Vec::new());
    }
    let lease = state.requests.acquire().await?;
    let model = ready_model(&app, &state).await?;
    state.touch();
    let vectors = tauri::async_runtime::spawn_blocking(move || {
        let _lease = lease;
        let _qos = BackgroundQos::engage();
        let mut model = model
            .lock()
            .map_err(|_| AppError::io("embedding model lock poisoned"))?;
        embed_batch::embed(&mut model, purpose, &texts)
    })
    .await
    .map_err(|err| AppError::io(format!("embedding task panicked: {err}")))?;
    // Stamped again on the way out: a long backfill batch must not look idle
    // just because it started fifteen minutes ago.
    state.touch();
    vectors
}

#[cfg(all(test, target_os = "macos"))]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires the downloaded model; exercises real unload/reload cycles"]
    fn repeated_idle_release_preserves_active_requests() {
        let _qos = BackgroundQos::engage();
        let state = EmbedState::default();
        let texts = vec!["Project planning and memory. ".repeat(100); embed_batch::BATCH_SIZE];
        let cycles = crate::embed_bench::parameter("KORE_EMBED_BENCH_CYCLES", 20, 50);
        for cycle in 0..cycles {
            let model = Arc::new(Mutex::new(crate::embed_bench::cached_model()));
            *state.runtime.lock().unwrap() = Runtime::Ready(Arc::clone(&model));
            state.idle_watchdog.store(true, Ordering::SeqCst);
            state.touch();
            assert_eq!(
                unload_if_idle(&state, IDLE_UNLOAD_AFTER, || panic!("recent model")),
                IdleCheck::Waiting
            );
            embed_batch::embed(&mut model.lock().unwrap(), EmbedPurpose::Document, &texts).unwrap();
            *state.last_used.lock().unwrap() = Some(Instant::now() - IDLE_UNLOAD_AFTER);
            assert_eq!(
                unload_if_idle(&state, IDLE_UNLOAD_AFTER, || panic!("active request")),
                IdleCheck::Waiting
            );
            drop(model);
            let mut published = false;
            assert_eq!(
                unload_if_idle(&state, IDLE_UNLOAD_AFTER, || {
                    assert!(!state.idle_watchdog.load(Ordering::SeqCst));
                    published = true;
                }),
                IdleCheck::Released
            );
            assert!(published);
            assert!(matches!(*state.runtime.lock().unwrap(), Runtime::Unloaded));
            crate::embed_bench::record("idle-released", "bounded", texts.len(), cycle, 0.0);
        }
    }
}

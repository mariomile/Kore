//! llama.cpp in-process. A [`Model`] owns its weights and its one context, so
//! dropping it (the app releases an idle model) frees both.

use std::ffi::{c_char, c_void, CStr};
use std::mem::ManuallyDrop;
use std::num::NonZeroU32;
use std::path::Path;
use std::sync::OnceLock;

use llama_cpp_2::context::params::{LlamaContextParams, LlamaPoolingType};
use llama_cpp_2::context::LlamaContext;
use llama_cpp_2::llama_backend::LlamaBackend;
use llama_cpp_2::llama_batch::LlamaBatch;
use llama_cpp_2::model::params::LlamaModelParams;
use llama_cpp_2::model::LlamaModel;
use llama_cpp_sys_2::{ggml_log_level, GGML_LOG_LEVEL_ERROR, GGML_LOG_LEVEL_WARN};

use crate::{truncate_and_normalize, MODEL};

/// CPU threads per embed. Embedding is background work, so it leaves most
/// cores to the app. (Apple Silicon runs the model on Metal anyway.)
const THREADS: i32 = 2;

/// The loaded model: its weights and one context over them.
pub struct Model {
    /// Borrows `weights`. Dropped first (see `Drop`), so the borrow never
    /// outlives the weights it points into.
    context: ManuallyDrop<LlamaContext<'static>>,
    /// Boxed so the address the context borrows stays put when `Model` moves.
    weights: Box<LlamaModel>,
    /// The longest input, in tokens, the context has embedded since it was
    /// built: what its output buffer is sized for (see [`Model::trim`]).
    grown_to: usize,
}

impl Drop for Model {
    fn drop(&mut self) {
        // SAFETY: dropped exactly once, here, before `weights` (fields drop
        // after this body runs).
        unsafe { ManuallyDrop::drop(&mut self.context) };
    }
}

/// Forwards llama.cpp's warnings and errors to the app log and drops the rest.
/// A failed load or context creation returns no reason, so the log is the
/// only place that has it.
unsafe extern "C" fn log_warnings(level: ggml_log_level, text: *const c_char, _: *mut c_void) {
    if level != GGML_LOG_LEVEL_WARN && level != GGML_LOG_LEVEL_ERROR {
        return;
    }
    // SAFETY: llama.cpp passes a NUL-terminated string that lives for the call.
    let text = unsafe { CStr::from_ptr(text) }.to_string_lossy();
    let text = text.trim_end();
    if level == GGML_LOG_LEVEL_ERROR {
        tracing::error!(target: "llama.cpp", "{text}");
    } else {
        tracing::warn!(target: "llama.cpp", "{text}");
    }
}

/// llama.cpp's backend, with its log routed to [`log_warnings`].
/// `LlamaBackend::init` succeeds only on its first call, so the first result
/// is kept for the process.
fn backend() -> Result<&'static LlamaBackend, String> {
    static BACKEND: OnceLock<Result<LlamaBackend, String>> = OnceLock::new();
    BACKEND
        .get_or_init(|| {
            // SAFETY: the callback is a plain function that reads only its
            // arguments. llama.cpp also routes ggml's log through it.
            unsafe { llama_cpp_sys_2::llama_log_set(Some(log_warnings), std::ptr::null_mut()) };
            LlamaBackend::init().map_err(|err| err.to_string())
        })
        .as_ref()
        .map_err(Clone::clone)
}

/// One embedding context over `weights`.
fn new_context(
    backend: &LlamaBackend,
    weights: &LlamaModel,
) -> Result<LlamaContext<'static>, String> {
    // SAFETY: `weights` is the boxed model of the `Model` that will own the
    // context: its heap address is stable and it outlives the context, which
    // `Model` drops first.
    let borrowed: &'static LlamaModel = unsafe { &*std::ptr::from_ref(weights) };
    let max_tokens = MODEL.max_tokens;
    borrowed
        .new_context(
            backend,
            LlamaContextParams::default()
                .with_embeddings(true)
                .with_pooling_type(LlamaPoolingType::Mean)
                .with_n_ctx(NonZeroU32::new(max_tokens))
                .with_n_batch(max_tokens)
                .with_n_ubatch(max_tokens)
                // An encode of more than one token runs on the batch
                // threads, and every input has at least BOS and EOS.
                .with_n_threads_batch(THREADS),
        )
        .map_err(|err| err.to_string())
}

/// The default offloads every layer to the GPU backend, which only the Apple
/// builds have (Metal). Other builds run on the CPU, and so does the iOS
/// Simulator: its Metal returns NaN embeddings.
fn model_params() -> LlamaModelParams {
    let params = LlamaModelParams::default();
    if cfg!(all(target_os = "ios", target_abi = "sim")) {
        params.with_n_gpu_layers(0)
    } else {
        params
    }
}

impl Model {
    /// Loads the model file at `path`.
    pub fn load(path: &Path) -> Result<Self, String> {
        let backend = backend()?;
        let weights = Box::new(
            LlamaModel::load_from_file(backend, path, &model_params())
                .map_err(|err| err.to_string())?,
        );
        let context = new_context(backend, &weights)?;
        Ok(Self {
            context: ManuallyDrop::new(context),
            weights,
            grown_to: 0,
        })
    }

    /// The unit vector of a search query.
    pub fn embed_query(&mut self, text: &str) -> Result<Vec<f32>, String> {
        self.embed(MODEL.query_prompt, text)
    }

    /// The unit vector of a note chunk.
    pub fn embed_document(&mut self, text: &str) -> Result<Vec<f32>, String> {
        self.embed(MODEL.document_prompt, text)
    }

    /// One unit vector of `MODEL.dims` for `prompt` followed by `text`.
    fn embed(&mut self, prompt: &str, text: &str) -> Result<Vec<f32>, String> {
        let input = format!("{prompt}{text}");
        let vocab = self.weights.vocab();
        let mut tokens = vocab.tokenize(input.as_bytes(), true, false);
        // ggml aborts the process when a batch is larger than `n_ubatch`, so
        // the input must fit the window. The cut keeps the closing EOS token.
        let max = MODEL.max_tokens as usize;
        if tokens.len() > max {
            let eos = vocab.should_add_eos().then(|| vocab.eos());
            tokens.truncate(max - usize::from(eos.is_some()));
            tokens.extend(eos);
        }
        let mut batch = LlamaBatch::new(tokens.len(), 1);
        // Every token is an output: an encode pools over all of them, and
        // llama.cpp warns on each call that marks fewer.
        batch
            .add_sequence(&tokens, 0, true)
            .map_err(|err| err.to_string())?;
        // The encode sizes the output buffer for this input before it can fail.
        self.grown_to = self.grown_to.max(tokens.len());
        self.context
            .encode(&mut batch)
            .map_err(|err| err.to_string())?;
        let full = self
            .context
            .embeddings_seq_ith(0)
            .map_err(|err| err.to_string())?;
        truncate_and_normalize(full, MODEL.dims)
    }

    /// Gives back the memory the context's inputs grew, for when a host's
    /// embedding goes quiet. Returns the tokens it had grown to, or `None`
    /// when there was nothing to give back.
    ///
    /// llama.cpp sizes a context's output buffer for logits over the whole
    /// vocabulary (262k floats, ~1 MiB per input token) even though an
    /// embedding never reads them. It allocates and zeroes the buffer whenever
    /// an input outgrows it and never shrinks it, so the buffer follows the
    /// longest input the context has seen: ~0.4 GiB after a full note chunk of
    /// prose, 2 GiB at the model's window. Only a fresh context (~9 ms, the
    /// weights stay loaded) gives it back.
    ///
    /// The context is deliberately not rebuilt between embeds. Doing that
    /// after every input over 256 tokens made a backfill allocate and zero
    /// the buffer again for almost every chunk: 5 to 8 GB a second on a
    /// 25k-chunk vault.
    pub fn trim(&mut self) -> Option<usize> {
        if self.grown_to == 0 {
            return None;
        }
        match backend().and_then(|backend| new_context(backend, &self.weights)) {
            Ok(fresh) => {
                // SAFETY: the old context is dropped exactly once, here, and
                // replaced at once, so `Drop` only ever sees the live one.
                unsafe { ManuallyDrop::drop(&mut self.context) };
                self.context = ManuallyDrop::new(fresh);
                Some(std::mem::take(&mut self.grown_to))
            }
            // The old context stays: it still embeds, only larger.
            Err(err) => {
                tracing::warn!(%err, "could not rebuild the embedding context");
                None
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Needs the model file: `KORE_EMBED_MODEL=/path/to/model.gguf
    /// cargo test -p kore-embed -- --ignored embeds_with_the_real_model`.
    #[test]
    #[ignore = "needs the model file"]
    fn embeds_with_the_real_model() {
        crate::prepare_process();
        let path = std::env::var("KORE_EMBED_MODEL").expect("KORE_EMBED_MODEL");
        let mut model = Model::load(Path::new(&path)).unwrap();
        let first = model.embed_document("Notes about gardening").unwrap();
        let again = model.embed_document("Notes about gardening").unwrap();
        let query = model.embed_query("Notes about gardening").unwrap();
        assert_eq!(first.len(), MODEL.dims);
        let norm = first.iter().map(|value| value * value).sum::<f32>().sqrt();
        assert!((norm - 1.0).abs() < 1e-4, "norm {norm}");
        assert_eq!(first, again);
        assert_ne!(first, query);
        // The context keeps what its inputs grew until it is trimmed, and a
        // trimmed one embeds the same.
        assert!(model.trim().is_some());
        assert_eq!(model.trim(), None);
        assert_eq!(
            model.embed_document("Notes about gardening").unwrap(),
            first
        );
        // An input past the model's window is cut to it.
        let long = model.embed_document(&"word ".repeat(5000)).unwrap();
        assert_eq!(long.len(), MODEL.dims);
        assert_eq!(model.trim(), Some(MODEL.max_tokens as usize));
        // A released model reloads cleanly (the app's idle unload).
        drop(model);
        let mut reloaded = Model::load(Path::new(&path)).unwrap();
        assert_eq!(
            reloaded.embed_document("Notes about gardening").unwrap(),
            first
        );
        // Multilingual: an Italian query lands nearer the Italian note on the
        // same topic than an unrelated English one.
        let note = reloaded
            .embed_document("Appunti sul giardinaggio e le piante")
            .unwrap();
        let other = reloaded.embed_document("Quarterly revenue report").unwrap();
        let ask = reloaded.embed_query("come curare le piante").unwrap();
        let dot = |a: &[f32], b: &[f32]| a.iter().zip(b).map(|(x, y)| x * y).sum::<f32>();
        assert!(dot(&ask, &note) > dot(&ask, &other));
    }
}

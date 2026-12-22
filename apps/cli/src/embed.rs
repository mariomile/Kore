//! Embeddings for semantic search, with the model file the apps share. The app
//! and the CLI both embed through `kore-embed` (EmbeddingGemma on llama.cpp),
//! so the same model and the same prompts make the vectors comparable. The
//! search side does not take that on trust:
//! before using the model it re-embeds one chunk the app stored and compares
//! vectors (`semantic.rs`), so a drift turns semantic search off instead of
//! quietly ranking by noise.
//!
//! Only `kore model --download` fetches the model; everything else reads it
//! where the apps keep it, or from `$KORE_MODEL_DIR` (a folder holding the
//! model file).

use std::cell::RefCell;
use std::path::{Path, PathBuf};

/// The model id the app records on every chunk. Vectors under any other id
/// are not comparable.
pub use kore_embed::MODEL_ID;

/// Output width of the model, and of the `embedding_vectors` column.
pub const DIMENSIONS: usize = kore_embed::DIMS;

/// The app's bundle identifiers, release first: Tauri's `app_data_dir` is
/// `<data dir>/<identifier>`, and the app keeps the model under `models/`.
const APP_IDENTIFIERS: [&str; 3] = [
    "app.kore.desktop",
    "app.kore.desktop.beta",
    "app.kore.desktop.dev",
];

/// Where to look for the model, in order: `$KORE_MODEL_DIR`, then each app
/// build's data dir.
pub fn candidate_dirs() -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    if let Some(value) = std::env::var_os("KORE_MODEL_DIR").filter(|value| !value.is_empty()) {
        dirs.push(PathBuf::from(value));
    }
    if let Some(data) = data_dir() {
        for identifier in APP_IDENTIFIERS {
            dirs.push(data.join(identifier).join("models"));
        }
    }
    dirs
}

/// Where `kore model --download` puts the model: `$KORE_MODEL_DIR`, or the
/// release app's folder, so every Kore on the machine shares one copy.
pub fn download_dir() -> Option<PathBuf> {
    candidate_dirs().into_iter().next()
}

/// The platform data dir Tauri's `app_data_dir` builds on.
fn data_dir() -> Option<PathBuf> {
    let home = std::env::var_os("HOME").map(PathBuf::from);
    if cfg!(target_os = "macos") {
        return home.map(|home| home.join("Library").join("Application Support"));
    }
    if cfg!(windows) {
        return std::env::var_os("APPDATA").map(PathBuf::from);
    }
    std::env::var_os("XDG_DATA_HOME")
        .filter(|value| !value.is_empty())
        .map(PathBuf::from)
        .or_else(|| home.map(|home| home.join(".local").join("share")))
}

/// The model file in the first candidate dir that holds the whole model.
pub fn locate_model() -> Option<PathBuf> {
    candidate_dirs()
        .iter()
        .find(|dir| kore_embed::model_downloaded(dir))
        .map(|dir| kore_embed::model_path(dir))
}

/// The loaded model. One query at a time, so a `RefCell` is all the
/// exclusivity llama.cpp's `&mut` embed needs.
pub struct Embedder {
    model: RefCell<kore_embed::Model>,
}

impl Embedder {
    /// Load the model file at `path`.
    pub fn load(path: &Path) -> Result<Self, String> {
        if !kore_embed::supported() {
            return Err("this machine cannot run the embedding model".to_string());
        }
        Ok(Self {
            model: RefCell::new(kore_embed::Model::load(path)?),
        })
    }

    /// The unit vector of a search query.
    pub fn embed_query(&self, text: &str) -> Result<Vec<f32>, String> {
        self.model.borrow_mut().embed_query(text)
    }

    /// The unit vector of a note chunk, as the app stores it.
    pub fn embed_document(&self, text: &str) -> Result<Vec<f32>, String> {
        self.model.borrow_mut().embed_document(text)
    }
}

/// Cosine similarity of two vectors (unit vectors: their dot product).
pub fn cosine(a: &[f32], b: &[f32]) -> f32 {
    let dot: f32 = a.iter().zip(b).map(|(x, y)| x * y).sum();
    let norm = |v: &[f32]| v.iter().map(|x| x * x).sum::<f32>().sqrt();
    let denominator = norm(a) * norm(b);
    if denominator == 0.0 {
        0.0
    } else {
        dot / denominator
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cosine_of_parallel_and_orthogonal_vectors() {
        assert!((cosine(&[1.0, 0.0], &[2.0, 0.0]) - 1.0).abs() < 1e-6);
        assert_eq!(cosine(&[1.0, 0.0], &[0.0, 3.0]), 0.0);
        assert_eq!(cosine(&[0.0, 0.0], &[1.0, 0.0]), 0.0);
    }

    #[test]
    fn a_folder_without_the_whole_model_is_skipped() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(kore_embed::model_path(dir.path()), b"partial").unwrap();
        assert!(!kore_embed::model_downloaded(dir.path()));
    }
}

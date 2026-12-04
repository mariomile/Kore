//! Opt-in native regression experiments. These never open a graph, download
//! a model, or call an external provider. See docs/memory-budget.md for usage.

use std::path::PathBuf;
use std::time::Instant;

use kore_embed::Model;

use crate::embed::EmbedPurpose;
use crate::{embed_batch, process_memory};

pub(super) fn cached_model() -> Model {
    let models_dir = PathBuf::from(
        std::env::var_os("KORE_EMBED_BENCH_MODELS")
            .expect("set KORE_EMBED_BENCH_MODELS to the app's populated models directory"),
    );
    assert!(
        kore_embed::model_downloaded(&models_dir),
        "missing the model file; the benchmark never downloads"
    );
    kore_embed::prepare_process();
    Model::load(&kore_embed::model_path(&models_dir)).expect("load the downloaded model")
}

pub(super) fn parameter(name: &str, default: usize, max: usize) -> usize {
    let value = std::env::var(name)
        .map(|value| value.parse().expect("integer benchmark parameter"))
        .unwrap_or(default);
    assert!(
        (1..=max).contains(&value),
        "{name} must be between 1 and {max}"
    );
    value
}

pub(super) fn record(phase: &str, mode: &str, count: usize, cycle: usize, elapsed_ms: f64) {
    let memory = process_memory::read(std::process::id()).expect("native footprint measurement");
    println!(
        "{}",
        serde_json::json!({
            "phase": phase, "mode": mode, "texts": count, "cycle": cycle, "pid": std::process::id(),
            "elapsedMs": elapsed_ms, "memory": memory,
        })
    );
}

#[test]
#[ignore = "requires the downloaded model; run alone with --ignored --nocapture"]
fn native_embedding_memory() {
    let count = parameter("KORE_EMBED_BENCH_TEXTS", 32, 1024);
    let cycles = parameter("KORE_EMBED_BENCH_CYCLES", 3, 50);
    let long_text =
        "Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu. ".repeat(40);
    let texts: Vec<_> = (0..count)
        .map(|index| format!("Document {index}. {long_text}"))
        .collect();
    record("before-load", "bounded", count, 0, 0.0);
    let _qos = crate::embed::BackgroundQos::engage();
    let started = Instant::now();
    let mut model = cached_model();
    record(
        "loaded",
        "bounded",
        count,
        0,
        started.elapsed().as_secs_f64() * 1000.0,
    );
    for cycle in 0..cycles {
        let started = Instant::now();
        let mut vectors = Vec::with_capacity(count);
        for batch in texts.chunks(embed_batch::BATCH_SIZE) {
            vectors.extend(
                embed_batch::embed(&mut model, EmbedPurpose::Document, batch)
                    .expect("bounded inference"),
            );
        }
        assert_eq!(vectors.len(), count);
        assert!(vectors.iter().all(|vector| vector.len() == kore_embed::DIMS
            && vector.iter().all(|value| value.is_finite())));
        record(
            "embedded",
            "bounded",
            count,
            cycle,
            started.elapsed().as_secs_f64() * 1000.0,
        );
        drop(vectors);
        let started = Instant::now();
        embed_batch::embed(
            &mut model,
            EmbedPurpose::Query,
            &["Find my notes about planning".to_string()],
        )
        .unwrap();
        record(
            "warm-query",
            "bounded",
            1,
            cycle,
            started.elapsed().as_secs_f64() * 1000.0,
        );
    }
    drop(model);
    record("model-dropped", "bounded", count, cycles, 0.0);
    for (seconds, delay) in [(1, 1), (5, 4), (15, 10), (30, 15)] {
        std::thread::sleep(std::time::Duration::from_secs(delay));
        record("settled", "bounded", count, cycles, seconds as f64 * 1000.0);
    }
}

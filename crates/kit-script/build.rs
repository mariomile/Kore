//! Embed the cyber-brain kit Kore ships (`kit/`, vendored by
//! `scripts/vendor-cyber-brain.mjs`) as `(relative path, contents)` pairs, so
//! the desktop app and the CLI can install it without bundled resources.

use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};

fn walk(dir: &Path, out: &mut Vec<PathBuf>) {
    let mut entries: Vec<_> = fs::read_dir(dir)
        .expect("read kit/")
        .map(|entry| entry.expect("kit entry").path())
        .collect();
    entries.sort();
    for path in entries {
        if path.is_dir() {
            walk(&path, out);
        } else {
            out.push(path);
        }
    }
}

fn main() {
    let kit = Path::new(env!("CARGO_MANIFEST_DIR")).join("kit");
    println!("cargo:rerun-if-changed={}", kit.display());
    let mut files = Vec::new();
    walk(&kit, &mut files);
    let mut code = String::from(
        "/// The kit Kore ships, file by file.\npub const BUNDLED_KIT: &[(&str, &str)] = &[\n",
    );
    for file in &files {
        println!("cargo:rerun-if-changed={}", file.display());
        let relative = file
            .strip_prefix(&kit)
            .expect("inside kit/")
            .to_string_lossy()
            .replace('\\', "/");
        writeln!(
            code,
            "    ({relative:?}, include_str!({:?})),",
            file.display().to_string()
        )
        .unwrap();
    }
    code.push_str("];\n");
    let out = PathBuf::from(std::env::var("OUT_DIR").expect("OUT_DIR")).join("bundled_kit.rs");
    fs::write(out, code).expect("write bundled_kit.rs");
}

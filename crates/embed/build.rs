//! Links clang's runtime library on macOS.
//!
//! ggml's Metal backend guards newer APIs with `@available(macOS 15.0, …)`.
//! When the deployment target is older than the version checked (the Mac app
//! targets macOS 11), clang turns each check into a call to
//! `__isPlatformVersionAtLeast`, which lives in compiler-rt
//! (`libclang_rt.osx.a`). clang links that library itself, but rustc's link
//! line does not, so the app fails to link without this.

use std::{env, process::Command};

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    let os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let arch = env::var("CARGO_CFG_TARGET_ARCH").unwrap_or_default();
    // Intel Macs use the stand-in without llama.cpp (see Cargo.toml).
    if os != "macos" || arch != "aarch64" {
        return;
    }
    let Ok(output) = Command::new("xcrun")
        .args(["clang", "--print-runtime-dir"])
        .output()
    else {
        println!("cargo:warning=xcrun not found: compiler-rt not linked");
        return;
    };
    let dir = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    if !output.status.success() || dir.is_empty() {
        println!("cargo:warning=clang --print-runtime-dir failed: compiler-rt not linked");
        return;
    }
    println!("cargo:rustc-link-search=native={dir}");
    println!("cargo:rustc-link-lib=static=clang_rt.osx");
}

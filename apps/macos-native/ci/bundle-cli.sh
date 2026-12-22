#!/bin/bash
# Builds what Kore Native for Mac ships for the agents, from master
# (ci/master-source.sh), as Tauri's build-sidecar.mjs stages it for Kore.app:
# the `kore` CLI (`kore mcp`, the skills' commands, `kore index`), the
# `kore-capture-host` the Chrome extension talks to, and the headless indexer
# `kore index` runs under Node. project.yml puts the two binaries beside the
# app's executable and the script in Resources, where `kore` looks for it.
set -euo pipefail
source "$(dirname "$0")/master-source.sh"
out="$root/apps/macos-native/CLI"
target=aarch64-apple-darwin
# Outside the temporary worktree, so the runner's Rust cache keeps it.
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target}"

cd "$src"
cargo build --release --locked -p kore-cli -p kore-capture-host --target "$target"
pnpm install --frozen-lockfile --filter "@kore/core..." --ignore-scripts
pnpm --filter @kore/core build:indexer
mkdir -p "$out"
cp "$CARGO_TARGET_DIR/$target/release/kore" "$CARGO_TARGET_DIR/$target/release/kore-capture-host" packages/core/dist/kore-indexer.mjs "$out/"
echo "kore CLI from $ref $sha: $(du -h "$out/kore" | cut -f1), capture host $(du -h "$out/kore-capture-host" | cut -f1), indexer $(du -h "$out/kore-indexer.mjs" | cut -f1)"

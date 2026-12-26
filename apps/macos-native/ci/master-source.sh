#!/bin/bash
# Sourced by the ci/bundle-*.sh scripts: checks out the newest master (or
# KORE_MASTER_REF, a sha for a rebuild of an old release) in a temporary
# worktree, sets `root` (this checkout), `src` (that worktree), `ref` and
# `sha`, and removes the worktree when the script exits.
#
# What Kore Native bundles from the shared code (the Kore Cloud Worker, the
# `kore` CLI) lives on master (AGENTS.md: Kore Cloud, the `kore` CLI and
# `kore mcp` stay on master and serve every app), never this branch's copy,
# which lags behind: a Native build always carries the latest without anyone
# moving a version by hand.
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
ref="${KORE_MASTER_REF:-master}"
src=$(mktemp -d)
trap 'git -C "$root" worktree remove --force "$src" >/dev/null 2>&1 || rm -rf "$src"' EXIT
git -C "$root" fetch --quiet --depth=1 origin "$ref"
git -C "$root" worktree add --quiet --detach "$src" FETCH_HEAD
sha=$(git -C "$src" rev-parse --short HEAD)

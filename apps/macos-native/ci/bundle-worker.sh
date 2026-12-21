#!/bin/bash
# Builds the Kore Cloud Worker that Settings > Sync uploads into the user's
# own Cloudflare account and puts it with its version where project.yml
# picks it up as a resource.
#
# The Worker lives on master (AGENTS.md: Kore Cloud stays on master and
# serves every app), so it is built from the newest master, never from this
# branch's copy of apps/cloud, which lags behind: a Native build always
# carries the latest Worker without anyone moving a version by hand.
# KORE_WORKER_REF picks another ref (a sha, for a rebuild of an old release).
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
out="$root/apps/macos-native/Worker"
ref="${KORE_WORKER_REF:-master}"
src=$(mktemp -d)
trap 'git -C "$root" worktree remove --force "$src" >/dev/null 2>&1 || rm -rf "$src"' EXIT

cd "$root"
git fetch --quiet --depth=1 origin "$ref"
git worktree add --quiet --detach "$src" FETCH_HEAD
sha=$(git -C "$src" rev-parse --short HEAD)

cd "$src"
export WRANGLER_SEND_METRICS=false
pnpm install --frozen-lockfile --filter "@kore/cloud..." --ignore-scripts
pnpm --filter @kore/cloud build
mkdir -p "$out"
cp apps/cloud/dist/worker/worker.js "$out/kore-cloud-worker.js"
sed -nE "s/.*WORKER_VERSION = '([^']+)'.*/\1/p" packages/core/src/cloud/worker-version.ts > "$out/kore-cloud-worker.version"
test -s "$out/kore-cloud-worker.version"
echo "Kore Cloud Worker $(cat "$out/kore-cloud-worker.version") from $ref $sha, $(wc -c < "$out/kore-cloud-worker.js") bytes"

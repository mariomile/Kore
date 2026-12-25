#!/bin/bash
# Builds the Kore Cloud Worker that Settings > Sync uploads into the user's
# own Cloudflare account (the same bundle Kore ships, apps/cloud) and puts
# it with its version where project.yml picks it up as a resource.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
out="$root/apps/macos-native/Worker"
cd "$root"
export WRANGLER_SEND_METRICS=false
pnpm install --frozen-lockfile --filter "@kore/cloud..." --ignore-scripts
pnpm --filter @kore/cloud build
mkdir -p "$out"
cp apps/cloud/dist/worker/worker.js "$out/kore-cloud-worker.js"
sed -nE "s/.*WORKER_VERSION = '([^']+)'.*/\1/p" packages/core/src/cloud/worker-version.ts > "$out/kore-cloud-worker.version"
test -s "$out/kore-cloud-worker.version"
echo "Kore Cloud Worker $(cat "$out/kore-cloud-worker.version"), $(wc -c < "$out/kore-cloud-worker.js") bytes"

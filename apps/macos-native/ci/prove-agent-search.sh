#!/bin/bash
# Proves the built app gives the agents search by meaning with no Tauri on the
# machine: its own `kore` downloads the model, embeds a small vault with the
# bundled indexer (no Node on the PATH) and finds a note that shares no word with the question.
# Usage: prove-agent-search.sh <path to Kore Native.app>
set -euo pipefail
kore="$1/Contents/MacOS/kore"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export KORE_MODEL_DIR="${KORE_MODEL_DIR:-$work/models}"
mkdir -p "$work/vault/notes"
printf '# Pricing\n\nWe charge forty euros per seat every month.\n' > "$work/vault/notes/pricing.md"
printf '# Garden\n\nTomatoes and basil grow on the balcony in June.\n' > "$work/vault/notes/garden.md"

"$kore" model --download | tail -1
PATH=/usr/bin:/bin "$kore" --graph "$work/vault" index --embed --json | tee "$work/index.json"
"$kore" --graph "$work/vault" search "how much does a subscription cost" --mode semantic --json | tee "$work/found.json"
python3 - "$work" <<'PY'
import json, pathlib, sys
work = pathlib.Path(sys.argv[1])
embedded = json.loads((work / "index.json").read_text())["embedded"]
assert embedded == 2, f"expected 2 notes embedded, got {embedded}"
found = json.loads((work / "found.json").read_text())
paths = [result["path"] for result in found["results"]]
assert found["mode"] == "semantic" and paths[:1] == ["notes/pricing.md"], found
print("agents find the pricing note by meaning")
PY

# How long a first index takes on this Mac: the engine has no JIT.
mkdir "$work/docs"
cp -R "$(git rev-parse --show-toplevel)/docs" "$work/docs/notes"
PATH=/usr/bin:/bin "$kore" --graph "$work/docs" index

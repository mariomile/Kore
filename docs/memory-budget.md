# Memory: where it goes, and what holds it down

Kore uses a native Tauri process, WebKit services, and optional helper
processes. Account for them separately. RSS measures resident pages; on macOS
physical footprint also accounts for charged nonresident memory. A process
with little RSS can still retain gigabytes. See the
[incident and remediation report](performance-audit-2026-08-27.md).

## Measure first

**Settings → About → Memory** reports native physical footprint, lifetime peak,
native RSS, and helper RSS (`memory_report`, `src/diagnostics.rs`).

- High native footprint identifies native retention even when RSS is small.
- Heavy helper RSS identifies subprocess memory, not allocations in Kore.
- Missing observations show `Unavailable`; failed process discovery is not
  reported as a healthy empty helper list.

On macOS and iOS, footprint and peak come from `proc_pid_rusage(RUSAGE_INFO_V4)`.
Other platforms return unavailable for these fields. Do not add footprint,
RSS, and peak: they overlap, and peak is historical.

WebKit content and GPU processes are XPC services launched by `launchd`, not
children of Kore. The report cannot establish their ownership or an app-wide
total. Use a separately attributed native WebKit capture; JavaScript heap
measurements are neither universally available nor a complete webview footprint.

## Helper processes

Every helper Kore spawns is started in **its own process group** and torn down
through `src/process_tree.rs`, never with a bare `kill` on the process we
happen to hold:

```
snapshot the tree  →  SIGTERM the group and every pid in it
                   →  short grace period
                   →  SIGKILL the survivors
                   →  reap the root
```

The snapshot has to come first. Once the root dies the kernel re-parents its
children to `launchd`, and a tree that was findable a moment ago is not. The
process group is what makes the strays findable anyway.

The teardown runs on every exit an agent run or terminal has:

| Path | Trigger |
|---|---|
| `agent_cli_stop` | the chat's stop button, a conversation switch, a new chat, a graph switch (the frontend aborts, which stops the run) |
| end of an agent run | the CLI exited on its own — leftover MCP servers are swept |
| `pty_close` | the terminal view unmounts |
| `AgentCliState::terminate_all` / `PtyState::close_all` | `RunEvent::Exit` — the app is quitting |
| routine script timeout | the tick's deadline (`src/routine_script.rs`) |

A descendant that deliberately detaches itself (double-fork plus `setsid`)
leaves the tree by construction and is out of reach; nothing the supported CLIs
run does that today.

## The embedding model

The native runtime runs EmbeddingGemma 300M (Q8_0, truncated to 256
dimensions) on llama.cpp, through the `kore-embed` crate (`crates/embed`).
The loaded model owns its weights (~330 MB file) and one context; dropping it
frees both. Apple Silicon runs it on Metal; other builds run on two CPU
threads. llama.cpp sizes the context's output buffer at ~1 MiB per input
token, allocates and zeroes it whenever an input outgrows it and never shrinks
it; only a fresh context (~9 ms, weights kept) gives it back. So the context
is kept through a burst of embeds and its buffer follows the burst's longest
input: 0.4 to 0.65 GiB after a full note chunk (400 to 650 tokens), 2 GiB at
the model's 2,048-token window. A backfill allocates it a few times as longer
chunks come, not once per chunk. The context is rebuilt once embedding has
been quiet for 30 seconds (`Model::trim`, from the idle watchdog, which looks
once a minute). The numbers behind this are under [Measurements](#measurements).

The production bounds are:

| Boundary | Limit and behavior |
|---|---|
| TypeScript inference request | At most 4 texts (`EMBEDDING_BATCH_SIZE`) |
| Native inference request | At most 4 texts and 128 KiB total UTF-8 input; reject before model work |
| Native model call | One text per call, truncated to the model's 2,048-token window |
| Native context | Kept through a burst, with ~1 MiB of output buffer per token of its longest input; rebuilt after 30 s without an embed |
| Background embedding | The backfill and live follow-ups wait until the keyboard and the scroll have rested for 2 s; a search and an explicit index rebuild do not wait |
| Native queue | At most 8 admitted requests, FIFO execution; overload is an explicit error |
| Blocking worker | One inference at a time; its admission lease survives caller cancellation until work finishes |
| Chunk length | At most 1,500 UTF-16 code units, including long unbroken spans and tail merging |
| Persistence | Ordered vectors accumulated per note, followed by one generation-pinned atomic replacement |
| Cancellation | Checked before work, between inference requests, and before replacement/removal |

The chunk limit preserves source offsets and surrogate pairs; at 1,500 code
units a chunk stays well inside the 2,048-token window, even for dense
multilingual text.

After fifteen idle minutes (checked once per minute), the runtime drops the
model and reports `unloaded`. An active request's model reference prevents
release. The watchdog disarms and publishes `unloaded` under the state lock,
so a concurrent reload cannot be followed by an obsolete unload event.

`unloaded` is distinct from `uninitialized`: only explicit opt-in can start
the initial model download. An embedding request can reload an already used
model and waits for a concurrent load to finish. Synchronization keeps following
note changes while the model is unloaded/loading; normal unload/reload no
longer starts another whole-graph backfill. Disabling semantic search or
switching graphs cancels pending work at request boundaries.

Dropping the model does not guarantee an immediate footprint decrease:
allocator and OS accounting can recover later. Measure release over time and
across repeated cycles instead of calling one high post-drop sample a leak.

### Reproduce the native experiments

These ignored tests require macOS and an **already downloaded** model. They
use synthetic text, never open a graph or send note content to a provider.
Run each experiment alone in a fresh process; concurrent builds distort
latency comparisons.

Stage the existing sidecars once per checkout, then build the test binary:

```sh
pnpm --filter @kore/desktop sidecar
cargo test -p kore-open --lib --locked --no-run
```

Set `KORE_EMBED_BENCH_MODELS` to the `models` directory under the app's data
directory. Use the test executable path printed by Cargo (named
`target/debug/deps/kore_open_lib-<hash>`):

```sh
export KORE_EMBED_BENCH_MODELS="$HOME/Library/Application Support/app.kore.desktop/models"
export KORE_EMBED_BENCH_BINARY='target/debug/deps/kore_open_lib-<hash>'
KORE_EMBED_BENCH_TEXTS=32 KORE_EMBED_BENCH_CYCLES=5 \
  "$KORE_EMBED_BENCH_BINARY" embed_bench::native_embedding_memory --ignored --exact --nocapture --test-threads=1
KORE_EMBED_BENCH_CYCLES=50 "$KORE_EMBED_BENCH_BINARY" embed::tests::repeated_idle_release_preserves_active_requests --ignored --exact --nocapture --test-threads=1
```

The synthetic texts reach the chunker's maximum length. Every inference
checks vector count, dimension and finite values. The lifecycle test forces
the idle timestamp, checks active-reference protection and repeats 20
releases by default (50 with the command above); it does not wait 15 minutes
or exercise a full GUI session. `KORE_EMBED_MODEL=<file> cargo test -p
kore-embed -- --ignored` checks the model itself (unit vectors, query and
document prompts, reload, an Italian query).

JSON records include PID, workload size, timing, footprint, peak and RSS;
post-drop samples occur at 1, 5, 15 and 30 seconds. Keep records and a source
revision with any result. These are native model experiments, not app-wide
memory or end-to-end search latency measurements.

### Measurements

**Measured 2026-08-30** (MiniLM on ONNX Runtime, before the move to
EmbeddingGemma on llama.cpp; debug build, 32 synthetic texts × 5 cycles):
peak native footprint 515 MB, model load 190 MB, no growth after idle model
drop across a 30s settle.

**Measured 2026-12-04** (EmbeddingGemma on llama.cpp, release build, M4 Pro):
phys_footprint ~95 MB after load, ~175 MB after embeds of any length with the
context rebuild (2.3 GB after a 2048-token input without it), back to ~170 MB
after dropping the model, flat across drop and reload cycles. A 200-word
chunk embeds in ~16 ms on Metal.

**Measured 2026-12-06** (0.171.0 re-embedding a vault of 4,792 notes into
43,234 chunks, M4 Pro with 24 GB and little of it free): 43,279 embeds in
seven and a half hours, half of them in the first. While the backfill ran,
`vm_stat` showed 325k to 470k zero-filled pages a second (5.3 to 7.7 GB/s,
against 0.1 to 0.3 GB/s at rest) and the compressor up to 3.3 GB/s. Every
chunk over 256 tokens rebuilt the context, so the next embed allocated and
zeroed the output buffer again. The Mac was short of memory before Kore added
to it: ten booted iOS simulators held free memory at 34 to 41% with 12 GB of
swap, and it was at 65% a minute after they were shut down. The context is
now kept through a burst, so the footprint holds the buffer until the trim.

Lab check of that change (Linux x86-64 on the CPU, a synthetic 6-layer model
in EmbeddingGemma's architecture with its 262,144-token vocabulary; 400
embeds, 60% of them full chunks of 330 to 450 tokens): 111.5 GiB zero-filled
in 89.6 s before, 1.7 GiB in 21.6 s after, the same peak footprint (782
against 775 MiB) and bit-identical vectors. With 3% of the chunks at 600 to
900 tokens: 117.8 GiB before, 2.7 GiB after, and 14.3 GiB had the context
been kept only up to 512 tokens.

**Measured 2026-12-07** (0.173.0 on the same Mac and vault in ordinary use;
the backfill had nothing left to do): in its first three and a half hours the
log shows twelve bursts of live embedding, each ended by `released the
embedding context's output buffer`. The longest input of a burst ran from 13
to 644 tokens, so the buffer never passed 0.63 GiB and was given back every
time. Five bursts peaked between 625 and 644 tokens, which puts a full
1,500-character chunk of real notes near 640 tokens, above the 330 to 450 the
lab assumed. The model was loaded and released idle six times. llama.cpp
logged no output warning, where 0.171.0 logged one per embed (43,279 the day
before).

## Indexing

Bulk index passes accumulate whole projections — note text, asset text,
previews, every projection row — before applying them in one transaction. A
count alone is a poor bound on that (256 long notes is nothing like 256 daily
notes), so the batch flushes on **either** a count cap or a byte budget
(`INDEX_APPLY_BATCH_SIZE` / `INDEX_APPLY_BATCH_BYTES`). Path-only batches —
removals and mtime re-stamps — carry no note content and keep a larger
transaction size (`INDEX_PATH_BATCH_SIZE`).

## Chat

A restored conversation lives whole in memory: every turn's parts, tool results,
model messages, and inlined image attachments. `loadChatMessages` therefore
restores the most recent `CHAT_HISTORY_TURN_LIMIT` turns rather than all of
them. It costs no context — what the model sees is already trimmed to its
budget by `fitToContextWindow`, from the newest turn backwards — and nothing is
lost, because the full conversation stays in the database.

**Closed 2026-08-30:** image attachment bytes now land in
`.kore/chat-attachments/<conversation>/<attachment>.<ext>` at send time and
the persisted row keeps only the path; a restored conversation renders the
file through the `kore-asset://` protocol and holds no base64. The bytes
come back (per send, per image) only when a BYOK payload needs a restored
turn's attachment; a fresh attachment keeps its in-memory `data:` URL for the
session that created it. Legacy rows with inlined `dataUrl` still load and
render; they age out of the history window rather than being migrated.
Deleting a conversation sweeps its attachment directory.

## Budgets

Targets, not guarantees — a change that pushes past one deserves a look before
it ships:

| State | Budget |
|---|---|
| Cold idle | < 400 MB |
| Normal vault, idle | < 700 MB |
| Editing / search | < 1 GB |
| Chat, normal use | < 1.2 GB |
| Indexing peak | < 1.5 GB |
| Agent running | < 2 GB app-owned |
| Growth over a 24h session | < 200 MB |

Use decimal MB/GB for these targets and name the included processes. The
incident remediation experiments measure only the native test process, so
they cannot certify these app-wide targets or the 24-hour row. Persistent
growth is a signal to inspect retained owners, not proof of a specific leak
or failed teardown.

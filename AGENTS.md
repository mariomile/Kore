# Working in the Kore repo

The guide for contributors and coding agents. Start with
[CONTRIBUTING.md](CONTRIBUTING.md); the rules below say where code goes, what
CI checks and how to run it.

### What we work on

Only **Kore Native**: the SwiftUI apps for Mac and iPhone (`apps/macos-native`
and `apps/ios-native`, on the branch `claude/project-thread-8mb9ds`), and what
those apps ship or talk to, which lives on `master`: Kore Cloud (`apps/cloud`),
the `kore` CLI that comes inside Kore for Mac (`apps/cli` and its crates), and
the parts of `packages/core` those two use.

**The Tauri versions are frozen.** Kore T (`apps/desktop`, on the desktop and on
the iPhone) gets no features, fixes, refactors, reviews or new tests. Touch it
only as far as `master` needs to compile and stay green when shared code
changes, and read it only to learn how something behaved. When a finding or a
request is about Kore T alone, say so in one line and leave it.

### Before you open a PR

- Branch from `master` and target it. PR titles are conventional commits; the
  title of a `feat` or `fix` becomes the changelog line.
- Run `pnpm check` and the tests closest to your change.
- Leave the version, `apps/desktop/CHANGELOG.md` and
  `.github/release-please/` alone: the Release PR moves them together.
- The repo is public. Use the test vaults and invented data: no captures from
  a real device, no real notes, no contact details.

### Heavy jobs on a Mac

Run every compile, full check or simulator run through `scripts/heavy
<command>`: it runs one at a time across the machine.

### What is Kore

Kore is an offline-first, Markdown-backed note-taking and agentic workspace built
with TypeScript, React, Rust, and Tauri. It originated from Reflect V2, but Kore
is the product and repository name; Reflect remains only in historical
upstream documentation and the Reflect V1 importer.

### Naming

**Kore** is the name of the SwiftUI apps for Mac and iPhone. The Tauri app is
shown to people as **Kore T**: `APP_NAME` in `apps/desktop/src/lib/app-name.ts`,
`src-tauri/Info.name.plist` and `en.lproj` for macOS, `KORE_DISPLAY_NAME` for
iOS. Use Kore T where the app speaks of itself as
the app on this device (menus, permissions, updates, "while Kore T is open"); the
product, the vault and Kore Cloud stay Kore. Only that shown name differs: its file stays `Kore.app`, so updates land in
place and the path agents run the CLI from keeps working.

Everything else a user sees, types, pastes, or finds on disk is **Kore**:

- the repository, the `productName` in `apps/desktop/src-tauri/tauri.conf.json`
  and its overlays (the bundle is `Kore.app`; the flavors are Kore / Kore
  Beta / Kore Dev), the iCloud Drive
  folder, the `kore` CLI and its `kore mcp` server,
  `$KORE_GRAPH`, the agent skills, `.koreignore`, and the `kore://` deep links;
- what Kore stores: the vault's runtime directory `.kore/`, asset
  descriptions `*.kore.md` (`koreAsset: true`), the tag-definition marker
  `kore: tag` (was `lore: tag`, rewritten on the next schema save), the
  `kore/` config directory, `kore.*` localStorage keys, the `kore-asset://`
  protocol, the `kore-export-*` classes of exported HTML, and the
  `app.kore.capture` native-messaging host.

Each stored name had a Reflect-era spelling (`.reflect/`, `*.reflect.md`,
`reflect-open/`, `reflect.*`, `app.reflect.capture`); the app and CLI migrate
it on first open without overwriting anything, and nothing writes the old
name again. Do not add new code that reads an old name outside those
migrations.

**Reflect** is the upstream project this repo forked from. Its name survives
only where it means that upstream app (the Reflect V1
importer) and in the changelog.
Code identifiers are Kore: `@kore/*` packages, `kore-*` crates, the
`kore-open` desktop crate and Xcode project, `kore-*` CSS classes. Never
introduce a new one: `pnpm lint:names` (`scripts/check-legacy-names.mjs`)
counts "reflect" per file against `scripts/legacy-names-baseline.json` and
fails when a file goes over it. When you remove names, lower the baseline
with `node scripts/check-legacy-names.mjs --update` in the same commit.

Earlier builds used older spellings, kept only as migration fallbacks so an
upgrade loses nothing:

- Apple identity is `app.kore.*`, `iCloud.app.kore` and `group.app.kore`
  (previously `app.lore.*`, inherited from upstream). On launch the desktop
  app moves `<data dir>/app.lore.<flavor>` into `app.kore.<flavor>`
  without overwriting (`apps/desktop/src-tauri/src/app_dir.rs`, which also
  moves the `reflect-open` config dir to `kore`).
- The keychain service in `apps/desktop/src-tauri/src/secrets.rs` is
  `"kore"`; reads fall back to `"lore"` and `"reflect-open"` and copy the
  entry forward, keeping the old one for now so a rollback still finds it.

### Product Principles

- **Daily notes first.** The app opens to today's note. All capture flows into the daily note by default.
- **Folders and types organize.** A folder is where a note lives; a type (a `type/…` tag with its properties and views) is what it is. `[[Wiki Links]]` connect notes across both. Only tags and folders organize: `up:` is hidden.
- **Markdown is the source of truth.** Notes are `.md` files (`daily/YYYY-MM-DD.md`, `notes/`). SQLite under `.kore/` is a rebuildable projection of the notes — with one durable exception: the `chat_*` tables hold AI chat history, which is not derivable from markdown. Index wipes and rebuilds must leave them untouched.
- **No Kore-hosted APIs.** LLM calls go directly to user-approved providers (OpenAI, Anthropic, etc.). Sync goes to Kore Cloud running in the user's own Cloudflare account (Plan 34), with GitHub/Git as a backup; with Kore Cloud on, the apps use no iCloud. Never proxy through Kore infrastructure.
- **BYOK AI.** AI features use user-supplied keys. Never assume Kore operates AI infrastructure.
- **`private: true` is a hard block.** Notes with this frontmatter flag must never have their content sent to any external service — AI, transcription, or otherwise. Enforce at every call site.
- **Keyboard-native UX.** Every core workflow must be reachable from the keyboard. This is product identity, not polish.
- **Minimal UI.** Do less, and do it well. Don't add surfaces that compete with the editor.
- **Secrets in the OS keychain.** API keys and credentials never go in markdown, Git, or `.kore/`.
- **Portable data.** Full export (JSON, markdown, HTML) must work from day one.
- **Native only.** The products are the SwiftUI apps; the Tauri versions are frozen ([What we work on](#what-we-work-on)). No Electron.
- **MIT open-source core.** Write as if the code is public and will be critiqued.

### Layering rules

From [CONTRIBUTING.md](CONTRIBUTING.md) — these decide *where* code goes, and
getting them wrong is the most common way a change is rejected in review:

- **Business logic lives in `packages/core`.** No file, DB, or AI logic in React
  components, hooks, or Tauri command handlers. Components call typed
  `@kore/core` bindings; `#[tauri::command]` handlers are thin wrappers over
  native primitives. Tiny dependency-free helpers shared across packages go in
  `@kore/utils`.
- **Rust owns capabilities, TypeScript owns policy.** A Rust command never
  encodes a product rule beyond the primitive it exposes — the watcher emits
  events; *what* to reindex is decided in core.
- **`@kore/core` and `@kore/db` never import `@tauri-apps/*`.** A host
  installs a transport at startup via `setBridge`
  (`packages/core/src/ipc/bridge.ts`): the desktop app adapts Tauri
  (`apps/desktop/src/lib/tauri-bridge.ts`), plain-browser dev installs the
  in-memory dev bridge (`apps/desktop/src/dev/`), and tests install fakes rather
  than mocking modules. Components and hooks never touch the bridge directly —
  they call a typed per-domain binding that funnels through `call` in
  `packages/core/src/ipc/invoke.ts`, where every response is zod-validated.

### Design system: always, no exceptions

Every pixel follows Kore's design system and
[docs/design.md](docs/design.md) (principles, tokens, states, motion). A
change that looks right but invents its own shape is rejected.

- **Tokens only.** Colors, type, spacing, radius, and motion come from
  `design-system/tokens/` through their Tailwind names (`bg-surface-hover`,
  `text-text-muted`, `bg-accent`, `bg-destructive`…). No hex values, no
  one-off sizes when a token exists. `pnpm lint:colors` enforces it (raw
  colors outside the tokens, WCAG AA for every theme and accent); a solid
  accent block is `bg-accent-fill text-text-on-brand`, a scrim `bg-scrim/NN`.
- **Primitives before custom UI.** Use `apps/desktop/src/components/ui/`
  and the icons in `apps/desktop/src/components/icons/`. Search fields:
  `ui/search-pill.tsx` on Mac, `mobile/search-input.tsx` on iPhone. Toggles:
  `ui/switch`. List/grid: `mobile/layout-toggle.tsx`. Folder rows on iPhone:
  `mobile/folder-row.tsx`. Never native inputs or checkboxes.
- **No new shapes.** Reuse the shapes the app already has: round icon
  buttons, pills, rounded cards, rounded list rows. Nothing square,
  full-bleed, or slab-like (a swipe action is a round button, not a coloured
  block). No divider lines between rows; separate with space or surface tone
  (Craft is the visual reference).
- **One accent, state as tone.** Only the accent and the status inks carry
  colour; hover, pressed, and selected are steps in the surface ramp.
- **Mac and iPhone stay coherent.** A UI change lands on both, in the same
  language.
- **Check before you show it.** Screenshot light and dark, check alignment,
  44pt touch targets, and every state (pressed, selected, disabled, empty),
  and compare with the screens around it. Third-party tools get their real
  logos, never initials.

### Checks CI runs that the daily loop doesn't

`pnpm check` (typecheck + lint) plus targeted tests is the daily loop described
below. These additional gates are what actually turn CI red:

- **Generated DB types.** After changing the SQLite schema
  (`crates/index-schema/`), run `pnpm --filter @kore/db db:codegen` and commit
  `packages/db/src/schema.gen.ts`. CI fails when it is stale.
- **Generated CLI tools.** In `apps/cli/src/mcp/`, `task-tools.gen.json` is
  written from `packages/core/src/tasks/task-tools.ts` and `memory-tools.gen.json`
  from `packages/core/src/cyber-brain/kit-tools.ts`. After changing either, a tool
  description included, run
  `npx vitest run --project core-node packages/core/src/headless/task-command.test.ts packages/core/src/cyber-brain/kit-tools.test.ts -u`
  and commit them: the cloud tests pass with a stale copy, CI doesn't.
- **Worker version.** Any change to what `apps/cloud` ships needs a new
  `WORKER_VERSION` (`packages/core/src/cloud/worker-version.ts`): apps install a
  Worker only when its version is newer, so the same number never reaches a user.
- **Rust is `fmt` + `clippy` + `test`.** `cargo fmt --all -- --check`,
  `cargo clippy --workspace --all-targets -- -D warnings`, then
  `cargo test --workspace`. Warnings are errors. Stage the sidecars once per
  checkout first (`pnpm --filter @kore/desktop sidecar`) or anything that
  compiles the desktop crate fails inside tauri-build.
- **iOS bindings.** Rust touching `apps/desktop/src-tauri` must also pass
  `cargo check -p kore-open --lib --target aarch64-apple-ios --no-default-features`.
  The TestFlight workflow is the only full iOS build and it never runs on PRs.
- **Both browser engines.** The `browser` Vitest project runs on Chromium *and*
  WebKit (the production Tauri webview engine) on every PR. Verify a `.test.tsx`
  on both:
  `KORE_TEST_BROWSER=webkit pnpm exec vitest run --project browser <path>`.
- **Performance gate.** The `performance gate` job (`pnpm --filter @kore/desktop perf`,
  `apps/desktop/e2e/perf-gate.mjs`) times note open, tab switch, typing, the
  save and daily scrolling on the `?seed=obsidian` vault at 4x CPU and fails
  when a median exceeds `apps/desktop/e2e/perf-budgets.json`. Run it locally
  when touching the editor, daily stream, indexing or startup. Budgets only go
  down: lower one when a change makes Kore faster, never raise one to get green.
- **PR jobs are path-scoped.** The `detect changes` job in `ci.yml` (`scripts/ci-plan.mjs`) skips the
  three Rust jobs when a PR touches no Rust (or a file Rust reads, such as the
  parity fixtures), and skips tests and the perf gate on docs-only PRs. When a
  crate starts reading a file outside its folder (`include_str!`, a fixture),
  add that path to its `RUST` pattern or its tests stop running on PRs.
- **WebKit runs on Linux for PRs** (`test webkit`, inside the Playwright
  image; bump its tag with the `playwright` dependency). Pushes to master also
  run it on macOS (`test webkit macOS`). A WebKit failure only on Linux is still
  a real failure to fix, not to skip.
- **Tauri retirement map.** The lint job runs
  `python3 scripts/tauri-retirement/inventory.py`: every Tauri command,
  route, setting, menu command, job, sidecar, deep link, CLI/MCP tool, Worker
  call and OS hook must sit in a capability of
  `scripts/tauri-retirement/map.json`, with its Native Mac and iPhone state.
  A Tauri change that adds one fails until you map it (`--unmapped` prints the
  lines). Each setting, page, command, link, chat tool and editor feature also
  gets its own line in `native`: where that app does it, or `gap: why`. Green
  takes tests that a release gate runs or the last full iPhone pass passed
  (rules: `native.py`).
  `tauri-retirement.yml` checks it all on the owner branches and probes a Mac
  without Tauri; Tauri leaves the Mac and the iPhone only when it prints
  "Tauri can be retired: YES".
- The eslint pass runs under `node --max-old-space-size=4096` deliberately — its
  type-aware rules peak just past the default heap on a stock runner, and
  without the flag the job dies with "JavaScript heap out of memory" instead of
  reporting a lint error. Keep the flag when touching those scripts.

### Guides for common changes

- Native command, the full Rust → bridge → zod → React path:
  [docs/contributing/adding-a-command.md](docs/contributing/adding-a-command.md)
- User setting (no Rust involved):
  [docs/contributing/adding-a-setting.md](docs/contributing/adding-a-setting.md)
- Editor session/adapter split and the save loop:
  [docs/contributing/editor-architecture.md](docs/contributing/editor-architecture.md)
- Test projects, the `.test.ts` vs `.test.tsx` routing rule, and the
  console-failure allowlist: [docs/contributing/testing.md](docs/contributing/testing.md)
- "Plan NN" in a code comment is the label of a past design; the comment
  itself carries the rule.
- Editor behavior (markdown round-tripping, keybindings, slash menus, wiki
  links, paste/drop) often bottoms out in Meowdown, a third-party editor
  (prosekit/meowdown) consumed as `@meowdown/core` / `@meowdown/react`. Kore
  does not own it and its maintainers won't change it for us: build editor features as Kore ProseMirror plugins (like
  `apps/desktop/src/editor/link-card-plugin.ts`), and patch it in `patches/`
  only when no plugin can do the job.

### Running tests

There are too many tests for you to run them all, so you will just have to run the ones that are specific to whatever logic you've written.

Local unit tests:

```bash
# Run vitest tests
pnpm test --run path/to/test
```

Desktop JS tests are split into Vitest projects (details in
`docs/contributing/testing.md`):

- `*.test.tsx` files run in a real browser via Vitest browser mode +
  Playwright (the `browser` project). Chromium by default;
  `KORE_TEST_BROWSER=webkit` runs WebKit (the engine of the production
  Tauri webview); `DEBUG=1` opens a headed window. One-time setup:
  `pnpm --filter @kore/desktop test:install`.
- `*.test.ts` files are pure logic and run in node (the `node` project). A
  logic test that drives the DOM is named `.test.tsx` so it lands in the
  browser project.
- `console.warn` / `console.error` fail tests (`vitest-fail-on-console`).
  Pre-existing noise is allowlisted in
  `apps/desktop/src/test-utils/allowed-console.ts`; PRs may only shrink that
  list, and a new entry needs a stated reason.

Rust tests (the Cargo workspace: desktop shell, `kore` CLI, capture host,
shared crates, and the Tauri plugins — see the layout below):

```bash
# Prefer per-crate runs; cargo test --workspace also works
cargo test -p kore-cli
cargo test -p kore-open
```

**Before any cargo build/check/test that compiles the desktop crate** (including
`--workspace` commands and clippy), the sidecars (the `kore` CLI and the
`kore-capture-host` native-messaging host) must be staged once per checkout:

```bash
pnpm --filter @kore/desktop sidecar
```

Otherwise tauri-build fails with `resource path binaries/<name>-<triple> doesn't exist`
(`pnpm tauri dev`/`build` stage them automatically; details in [docs/cli.md](docs/cli.md)).

### Repo layout

Kore is a **Turborepo + pnpm monorepo** around a **Tauri 2** desktop/mobile app: a
React + TypeScript frontend bundled by Vite, embedded in a Rust native shell. The Rust
crates form a single **Cargo workspace** rooted at the repository root.

```
Kore/
├── apps/
│   ├── desktop/            # @kore/desktop — the Tauri 2 app
│   │   ├── src/            # React frontend (main.tsx, app.tsx, desktop-root.tsx, platform-root.tsx,
│   │   │                   #   components/, editor/, hooks/, lib/, mobile/, providers/, routing/,
│   │   │                   #   styles/, dev/, test-utils/); calls Rust via @tauri-apps/api
│   │   ├── src-tauri/      # Tauri native shell (Rust crate `kore-open`)
│   │   │   ├── src/        # lib.rs (#[tauri::command] handlers, plugins), db/, fs/, git/,
│   │   │   │               #   icloud/, conflict/, plus per-feature modules (watcher.rs,
│   │   │   │               #   embed.rs, secrets.rs, settings.rs, calendar.rs, …)
│   │   │   ├── tauri.conf.json          # build hooks, windows, bundle targets (incl. iOS)
│   │   │   ├── tauri.<platform>.conf.json  # desktop overlays: bundle the kore CLI sidecar
│   │   │   ├── tauri.{dev,beta,ios,ios.dev}.conf.json  # flavor overlays (Kore Dev / Beta / iOS)
│   │   │   ├── capabilities/            # Tauri 2 permission grants (default/desktop/ios/mobile)
│   │   │   ├── icons/, icons-beta/, icons-dev/  # App icons per release channel
│   │   │   ├── gen/                     # Generated schemas + platform projects (hand-written
│   │   │   │                            #   Swift for widgets/share lives under gen/apple/)
│   │   │   ├── xcode-scripts/          # Xcode build phases
│   │   │   └── ios.project.yml          # iOS XcodeGen template
│   │   ├── scripts/        # build-sidecar.mjs, generate-icons.mjs, release-macos.mjs,
│   │   │                   #   release-ios.mjs (+ their .test.mjs suites)
│   │   ├── e2e/            # run-e2e.mjs — Chromium smoke of the Vite app (no Tauri shell)
│   │   ├── dist/           # Vite build output (frontendDist in tauri.conf.json)
│   │   └── public/         # Static assets served by Vite
│   ├── cli/                # `kore` — self-contained Rust read/discovery/capture CLI (docs/cli.md);
│   │                       #   `kore index` hosts the core's indexer under Node
│   ├── cloud/              # @kore/cloud — Kore Cloud, the always-on Worker (D1 + MCP + OAuth +
│   │                       #   app sync) that setup deploys to the user's own Cloudflare (Plan 34)
│   ├── extension/          # @kore/extension — Chrome MV3 capture extension (WXT; see its README)
│   ├── native-host/        # `kore-capture-host` — native-messaging spooler sidecar (Plan 11)
│   ├── ios-native/         # Kore Native for iPhone: on its own branch
│   └── macos-native/       # Kore Native for Mac: on its own branch
├── packages/
│   ├── core/               # @kore/core — the TS business logic (markdown/, indexing/, graph/,
│   │                       #   embeddings/, ai/, settings/, tags/, sync/, actions/, ipc/, …)
│   ├── db/                 # @kore/db — generated Kysely schema + the IPC dialect
│   └── utils/              # @kore/utils — small dependency-free helpers (ISO date math)
├── crates/
│   ├── embed/              # The local embedding model: pinned spec, download, llama.cpp inference
│   ├── kit-script/         # The vault's memory kit (cyber-brain, Plan 35): detection, script trust
│   ├── vendor/             # Vendored crates.io sources with a minimal fix ([patch.crates-io])
│   ├── index-schema/       # Shared SQLite migrations for <graph>/.kore/index.sqlite
│   │                       #   (one schema for the desktop writer + CLI reader)
│   ├── index-store/        # The index write path + read guard, shared by the desktop
│   │                       #   writer and the CLI's headless indexer (`kore index`)
│   ├── graph-paths/        # Shared graph-relative path classification + vault walker
│   │                       #   (kept in lockstep with packages/core/src/graph/paths.ts)
│   └── note-policy/        # Shared frontmatter parsing + first-H1 title extraction
│                           #   (one policy for the desktop backup path + CLI reader)
├── plugins/                # First-party Tauri 2 plugins: tauri-plugin-keyboard (iOS keyboard
│                           #   pinning + haptics), tauri-plugin-recording (native audio memos)
├── skills/                 # The agent skills the app installs (graph, kore-markdown, …)
├── fixtures/               # TS ↔ Rust parity corpora (fold keys, path classification,
│                           #   frontmatter/index parity — see fixtures/parity/README.txt)
├── design-system/          # Design tokens + the Inter webfont (see design-system/readme.md)
├── docs/                   # Product/architecture docs + plans/, decisions/, contributing/, porting/
├── Cargo.toml              # Root Cargo workspace: kore-open, kore-cli, kore-capture-host,
│                           #   kore-index-schema, kore-index-store, kore-graph-paths,
│                           #   kore-note-policy, kore-embed, kore-kit-script, and
│                           #   the two Tauri plugins
└── turbo.json, pnpm-workspace.yaml
```

### Related repos

- **Meowdown:** [prosekit/meowdown](https://github.com/prosekit/meowdown); clone
  it locally when investigating (no fixed checkout path is assumed). Meowdown is a
  third-party hybrid/live-preview Markdown editor that Kore uses through
  `@meowdown/core` and `@meowdown/react`; Kore does not own it, and its
  maintainers won't make changes for us. When investigating
  editor behavior, markdown round-tripping, keybindings, slash menus, wiki links,
  task checkboxes, paste/drop handling, or mobile editor quirks, check that repo
  as well as this one. Build Kore's own editor features as ProseMirror plugins in
  this repo (like `apps/desktop/src/editor/link-card-plugin.ts`); use a pnpm
  patch in `patches/` only when no plugin can do it, and offer an upstream PR
  for real Meowdown bugs without depending on it landing.

**Design system resources**

The rules are in [Design system](#design-system-always-no-exceptions) above. Note that
`design-system/` carries the design **tokens** and the Inter webfont, and
nothing else: UI primitives are the shadcn components in
`apps/desktop/src/components/ui/`, and icons come from
`apps/desktop/src/components/icons/`. Key resources:

- `design-system/tokens/`: CSS custom properties for color, typography, spacing, and motion
- `design-system/styles.css`: global entry point that imports all tokens
- `apps/desktop/src/components/ui/`: the shadcn components. Check here before building custom UI
- `docs/design.md`: the design reference — principles, token usage, states (hover / focus / disabled), overlays, motion, do/don't
- The fork's own design language is described in the README
- `pnpm lint:colors` (`scripts/check-colors.mjs`, part of `pnpm lint`): a raw color (hex, `rgb()`/`hsl()`/`oklch()`, Tailwind palette classes like `bg-red-500` or `text-white`) outside `design-system/tokens/` fails, unless its file is in `scripts/colors-allowlist.json` with a reason and the exact count. It also resolves the token cascade for every theme and preset accent and fails a text/background pair under WCAG AA. Overlays use `bg-scrim/NN`, never `bg-black/NN`.

**Frontend ↔ Rust bridge**

- Define commands in `apps/desktop/src-tauri/src/` (registered in `lib.rs`'s `invoke_handler`) with `#[tauri::command]`.
- Call them from the frontend through a typed `@kore/core` binding that funnels through `call` in `packages/core/src/ipc/invoke.ts` (see [Layering rules](#layering-rules) and `docs/contributing/adding-a-command.md`); components never `invoke` directly.
- Add Tauri plugins in `apps/desktop/src-tauri/Cargo.toml` (Rust) and grant permissions in `apps/desktop/src-tauri/capabilities/`.

**Common commands** (run from the repo root)

```bash
pnpm dev              # turbo dev across packages (Vite on http://localhost:1420)
                      #   add ?platform=ios to the URL to preview the MOBILE tree in a
                      #   plain browser (dev-only in-memory bridge + seeded demo graph)
pnpm tauri dev        # Full Tauri app with hot reload (stages the CLI sidecar first)
pnpm tauri:dev        # `pnpm tauri dev` with the dev overlay → the "Kore Dev" flavor (green icon, own identifier, own `kore-dev` config dir and keychain service, so it never opens the installed app's vaults; coexists with Kore / Kore Beta)
pnpm build            # turbo build pipeline → apps/desktop/dist/
pnpm tauri build      # Native app bundle, incl. the kore CLI sidecar
pnpm tauri:ios:dev "iPhone 17 Pro"  # Run the Tauri iOS target in the simulator (docs/contributing/mobile-simulator.md)
pnpm release:ios preflight --build-number=123  # Check iOS/TestFlight signing, App Store Connect app record, and upload auth
pnpm release:ios testflight --build-number=123 --wait  # Build and upload the iOS app to TestFlight
```

**iOS simulator**

The mobile app is the Tauri iOS target of `apps/desktop`, not a separate
package. Use `pnpm tauri:ios:dev "iPhone 17 Pro"` from the repo root (or
`pnpm tauri:ios:dev --host` for a physical device); debug builds are the dev
flavor (`app.kore.ios.dev`, shown as `Kore Dev`) and need that script's
config overlay, so do not run plain `tauri ios dev`. List
available simulator names with `xcrun simctl list devices available`. The first
run can be quiet while Xcode compiles Rust, Swift plugin code, and native
dependencies. See `docs/contributing/mobile-simulator.md` before committing
changes under `apps/desktop/src-tauri/gen/apple/`, because Tauri/Xcode may
normalize generated project and plist files.

**iOS TestFlight**

Use `pnpm release:ios` for TestFlight work; do not hand-roll `tauri ios build`
and `altool` unless debugging the helper itself. Start with
`pnpm release:ios preflight --build-number=<number>`, then run
`pnpm release:ios testflight --build-number=<number> --wait` or upload an
existing IPA with `pnpm release:ios upload --ipa=<path> --wait`.

The iOS bundle identifier is `app.kore.ios`, intentionally separate from the
old Capacitor TestFlight app (`app.reflect.ReflectMobile`). The release helper
verifies the IPA bundle identifier and `ITSAppUsesNonExemptEncryption=false`
before upload. See `docs/ios-testflight.md` for App Store Connect setup, local
keychain fallback (`reflect-notary`), API key CI secrets, and troubleshooting.

# Code Conventions

Write code as if this open-source repository will be reviewed closely by other
engineers. Favor small, composable modules, explicit contracts, tests that
document behavior, and the existing local patterns over new abstractions.

## Structured Code Style

- Keep files focused and single-responsibility. Split out helpers, hooks, and
  components when a module starts doing more than one thing.
- Use kebab-case for directories, TypeScript files, and React component files.
- Prefer `@/` imports where the project already uses them.
- Avoid comments unless they explain non-obvious decisions or complex logic.
  Do not add comments that merely restate the code.
- Always write documentation for public APIs.
- Never use single-character variable names.
- Always run build/typecheck/lint before declaring implementation work done.

## TypeScript

- Prefer interfaces for object definitions.
- Use type aliases for unions, intersections, and mapped types.
- Never use `any` or `as any`.
- Avoid type assertions unless they are genuinely necessary.
- Use strict, idiomatic TypeScript with proper null handling.
- Use discriminated unions and type guards for variant data. Export helper
  predicates when they clarify a public contract.
- Use readonly fields for immutable data.
- Use generics for reusable type patterns.
- Keep shared types in `types.ts` files or close to their consumers when local.
- Use explicit return types for public functions.
- Prefer function declarations for named functions and arrow functions for
  callbacks.
- Prefer async/await over Promise chains.
- Prefer functional patterns over classes.

## Data Boundaries

- Use Zod for all incoming or untrusted data, including JSON, IPC payloads,
  external API responses, file-derived metadata, and worker payloads.
- Normalize casing once at the boundary; TypeScript types should be camelCase.
- Do not use type assertions to parse JSON.
- When pulling database types from Kysely, use the appropriate helper type such
  as `Selectable<T>`, `Insertable<T>`, or `Updateable<T>` instead of raw table
  types in public function parameters or returns.
- Handle Promise rejections properly, but do not add broad defensive error
  handling unless the call site needs it.

## React

- Favor named exports for components.
- Keep one React component per file unless a tiny private helper component is
  inseparable from its parent.
- Name React props interfaces with the component name plus `Props`, for example
  `ButtonProps`.
- Do not add `use client` or `use server` directives.
- Do not `import * as React from 'react'`; import the specific React APIs.
- Never call hooks conditionally.
- Keep logic as low as possible in the tree. Prefer providers and small hooks for
  shared state.
- Move large mutation handlers, parsing, persistence, and business logic into
  helpers or hooks instead of embedding them inside components.
- `zod` and `react-hook-form` are available; use them for validated forms.

## UI and Styling

- Use Tailwind CSS, React, shadcn/ui components, Radix, and Tailwind Aria.
- Icons come from `@/components/icons` and nowhere else — one Solar-derived
  family, documented in `apps/desktop/src/components/icons/readme.md`. Add a
  missing glyph to that set instead of importing a second icon library.
- Generate responsive designs and provide default props for reusable React
  components.
- Always check `apps/desktop/src/components/ui/` before building custom UI.
- For popups, popovers, dropdowns, dialogs, tooltips, menus, comboboxes, and
  other overlays, use the existing shadcn component from
  `apps/desktop/src/components/ui/`. If the shadcn primitive is missing locally,
  install or generate it there and use it. Never hand-roll an overlay primitive
  when shadcn already covers it.

### Purpose

This is the one guide for every agent working in the Kore repo (Claude Code
imports it from `CLAUDE.md`; Codex and others read it directly). Rules live
here and nowhere else in the repo: edit this file, never a copy.

Start every session with these four reads:

1. **[Where Kore is today](#where-kore-is-today)** below: which app you are
   working on, which branch holds it, and how it ships.
2. **[Team rules](#team-rules)**: Mario's standing rules. They win over any
   generic guidance further down.
3. **[Development process](#development-process)**: the Matt Pocock skills
   flow every change follows.
4. The section for the area you touch (layering, design system, CI gates,
   release, tests).

### Where Kore is today

Kore is Mario's local-first notes app and the memory vault for all his
agents: plain Markdown in a folder he owns, openable in Obsidian, Notion-level
UX. Four products share the vault format:

| Product | Code | Branch | Ships as |
| --- | --- | --- | --- |
| **Kore Native for iPhone** (SwiftUI, TextKit 2) | `apps/ios-native/` | `claude/project-thread-8mb9ds` | TestFlight app `app.kore.native.proto` via `apps/ios-native/scripts/testflight.sh <version>` |
| **Kore Native for Mac** (SwiftUI + AppKit/TextKit 2, macOS 27) | `apps/macos-native/` (compiles the iPhone app's `Vault/`, `Search/`, `Sync/` in place, see its `project.yml`) | `claude/project-thread-95ndvb` | DMG from `.github/workflows/macos-native-dmg.yml` on a push whose commit message holds `[dmg]` |
| **Kore (Tauri)** Mac, iPhone, Windows | `apps/desktop/`, `packages/`, `crates/` | `master` | releases stopped; ships only when Mario asks for a **bump** (below) |
| **Kore Cloud** (Cloudflare Worker: D1, R2, MCP, OAuth, sync) | `apps/cloud/` | `master` | `kore-cloud-worker.yml` publishes each `master` build to the `kore-cloud-worker` branch; the Mac app installs it into the user's own Cloudflare |

What that means for your work:

- **Native is the product; Tauri is the spec.** Since 2026-12-18 all effort
  goes to the two Native apps, which must replace Tauri. The Tauri app gets
  no new features, only the bug fixes Mario asks for. Once Native replaces it
  on the Mac and the iPhone it stays only as the Windows and Linux app (Mario
  2026-12-21), so `apps/desktop/` is not deleted. Its behaviour is the
  executable spec Native copies flow by flow (sync included); the UX is
  renewed only where native does better.
- **The Native apps are not on `master`.** They live on their owner branches
  above, together with their workflows (`.github/workflows/ios-native-*.yml`,
  `macos-native-*.yml`, `native-*.yml`). Read them with
  `git fetch origin <branch>` and `git show FETCH_HEAD:<path>`. Each app's
  `README.md`, `CHANGELOG.md` and `bench/` hold its own run and gate notes.
- **Owner branches merge and release; features get their own branch.** A
  big Native feature is cut from the owner branch, runs cloud CI on its own
  branch, and hands its sha to the owner branch. Kore Cloud, the `kore` CLI
  and `kore mcp` stay on `master` and serve every app.
- **Kore Cloud is the sync hub** for Mac, iPhone and remote agents (`/mcp`).
  With Kore Cloud on, neither app uses iCloud; GitHub is a backup only.
- **Look up live state instead of trusting a number here:** the Tauri version
  is `apps/desktop/package.json`, the Native versions are the top of each
  app's `CHANGELOG.md` on its branch, the release history is
  `docs/STATE.md` (newest first) and `gh api repos/mariomile/Kore/releases`.

### Team rules

Mario's standing rules for this repo, each from his own words. They apply to
every app unless a rule names one.

- **Speed first.** Keystroke under 16 ms, save under 50 ms, tab switch under
  50 ms, note open under 100 ms, no main-thread task over 50 ms. Native runs
  at 120 Hz with no dropped frame (8.3 ms budget). Perf budgets only go down.
- **Design at the top 0.01%.** Kore's design system and tokens on every
  pixel (see [Design system](#design-system-always-no-exceptions)), Craft as
  the visual reference, real brand logos, nothing that looks AI-made.
  Editor interactions hold Craft-level precision: selection starts at the
  first letter, highlights run as whole contiguous lines, nothing spills out
  of a block selection.
- **Mac and iPhone together.** Every change lands on both, in the same
  language. Native keeps a flow-level parity list against Tauri; a Native
  build ships with no Tauri flow missing or untested.
- **Grill before building.** A new feature or solution starts with the
  questions Mario has to answer, one at a time, each with options and a
  recommendation; then a mock with before and after, light and dark, which
  you critique yourself before showing; then code. Bug fixes and parity
  copies of Tauri skip the grill.
- **Prove it on the real app.** No Native DMG or TestFlight build ships
  without end-to-end flow tests on the real, signed app (simulator for
  iPhone): `apps/ios-native/scripts/testflight.sh` refuses to upload until
  `e2e-gate.sh` and `release-gate.sh` (or `quick-gate.sh` within 24 h of a
  full pass) passed on the exact code it ships.
- **Structural fixes only.** Pick the solution that is right for the long
  term, at the root cause. Reuse the canonical helper rather than duplicate
  code.
- **Review before every PR.** Run the
  `anthropic-skills:thermo-nuclear-code-quality-review` skill on the diff and
  apply its findings before opening the PR, then
  `mattpocock-skills:code-review` (see
  [Development process](#development-process)).
- **Evidence in every PR.** Put light and dark screenshots of a visual change
  in the PR body (commit them to `.pr-shots/<n>/`, link
  `blob/<sha>/<path>?raw=true`, drop the folder in the next commit).
- **This repo is public.** Captures from Mario's devices, real vault text, run
  logs and names of real people never go in it, not even as bug evidence or a
  test fixture: use the test vaults and invented data, and keep device
  captures in the project's private files. `scripts/check-public-content.mjs`
  fails a PR that adds a picture outside the app's assets or a personal
  contact detail; it cannot read a screenshot, so look at each one.
- **Merge on green.** Arm auto-merge right after opening a PR
  (`gh api -X PUT repos/mariomile/Kore/pulls/<n>/ccr/auto_merge -f merge_method=squash`):
  it cannot be armed once CI is already green. Mario has standing approval
  for merging and releasing green, reviewed work, Native builds included.
- **Wording.** The user-facing word is "vault", never "graph" (Graph is only
  the visual view); the app's only name is Kore (see [Naming](#naming)).
  Release notes are English.
- **No feature for what the AI chat already does.**

### Development process

Development follows Matt Pocock's skills (`mattpocock-skills`, Mario
2026-12-21), on top of the team rules above. Two kinds of skill:

- **You start these** with the Skill tool, by full name:
  `mattpocock-skills:` `grilling`, `domain-modeling`, `prototype`, `tdd`,
  `code-review`, `pr`, `diagnosing-bugs`, `research`, `codebase-design`,
  `writing-for-agents`.
- **Only Mario starts these**, by typing them (the plugin sets
  `disable-model-invocation`): `/ask-matt`, `/grill-with-docs`, `/to-spec`,
  `/to-tickets`, `/implement`, `/retro`, `/triage`, `/wayfinder`,
  `/improve-codebase-architecture`. When the work calls for one and Mario has
  not typed it, do the equivalent below, or name the command to him.

The main flow for an idea:

1. **`/grill-with-docs`** sharpens the idea and records terms in
   `GLOSSARY.md` and decisions in `docs/decisions/`. This is the
   grill-before-building rule. Your equivalent: `grilling` plus
   `domain-modeling`, the two skills it calls.
2. **`prototype`** when a question needs a runnable answer (state, a UI to
   look at).
3. A multi-session build goes **`/to-spec`** then **`/to-tickets`**, then
   **`/implement`** per ticket; a small one goes straight to **`/implement`**.
   Your equivalent of `/implement`: build with **`tdd`**, one red-green slice
   at a time, and close with **`mattpocock-skills:code-review`** (Claude
   Code's own `/code-review` is a different skill). **`pr`** shapes the PR
   body.
4. **`/retro`** after the build, especially one that went sideways: its
   fixes land in this file, in CI checks or in tooling.

Other entries: **`diagnosing-bugs`** for a hard bug or a regression (a red
loop first), **`/triage`** for incoming issues, **`/wayfinder`** for an
effort too big for one session, **`/improve-codebase-architecture`** for
upkeep. **`writing-for-agents`** is the reference when you edit this file.

### Agent skills

#### Issue tracker

GitHub Issues on `mariomile/Kore`, a public repo, through `gh api` (REST).
See `docs/agents/issue-tracker.md`.

#### Triage labels

The five default roles (`needs-triage`, `needs-info`, `ready-for-agent`,
`ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

#### Domain docs

Single-context: `GLOSSARY.md` at the root, decisions in `docs/decisions/`.
See `docs/agents/domain.md`.


### Execution discipline

Finish the current task with the minimum sufficient approach. Do not add
engineering, abstractions, tests, or process that the requested outcome does not
need. Planning can be rigorous, but execution should stay lean. If the clean
design requires a broader change, stop and explain why instead of quietly
expanding scope. Minimum scope never means a shortcut: inside the scope,
pick the structurally right fix (see [Team rules](#team-rules)).

#### Workflow

1. Understand the requirement before touching code. Do not change code and then
   infer the intent from the result.
2. Work single-threaded by default. Split work across agents only after the task
   has proven that parallel ownership will help.
3. Enable only the skills the task actually needs. Do not install heavyweight
   process skills for a small change.
4. Before execution, write the smallest useful plan for non-trivial work:
   - Goal
   - Non-goals
   - Acceptance criteria
   - What stays untouched

#### Failure modes

Avoid these patterns:

1. Fixing only the visible symptom before understanding the requirement.
2. Piling patches, compatibility layers, duplicate implementations, or copies on
   top of a root-cause fix that could have stayed clean.
3. Redesigning an area repeatedly and making every maintenance pass expensive.
4. Continuing from a false premise. Correct the premise before adding more
   reasoning.
5. Reading the code directly but using search or guessing instead of the evidence
   already available.
6. Adding tests as cover for expanded scope, new abstractions, or insufficient
   understanding.

#### Action boundaries

Before starting, restate what the user wants, the intended scope, what is
explicitly out of scope, and the definition of done when any of those are not
already obvious from the request.

Any irreversible operation requires explicit user authorization before execution.
The following are normally reversible and do not require a separate confirmation
when they are already within the requested scope:

- Git revert, restore, or branch switch
- Moving files to a backup directory inside the repo
- Running tests, viewing diffs, generating plans, or read-only analysis

Stop and switch to a smaller plan if you catch yourself:

- Adding abstraction, framework, or configuration layers the task does not need
- Designing for possible future use
- Stacking constraints only to satisfy earlier constraints
- Touching many unrelated files
- Creating a second implementation to preserve obsolete logic
- Using test additions as the reason to keep building

#### Testing discipline

Tests serve the current change's acceptance criteria and nothing else.

##### Fast lane for small, localized changes

Use this lane for copy, spacing, sizing, truncation, icon, color, and other
small UI or behavior adjustments whose scope is already clear.

1. Inspect only the directly relevant component and its nearest existing test
   or established analogue. Do not reopen broad architecture or product
   research unless the local evidence reveals a real dependency.
2. Touch the smallest practical file set, normally no more than two or three
   source/test files. Do not refactor adjacent code or redesign the underlying
   abstraction.
3. Run the closest existing targeted test and one typecheck (`pnpm typecheck`,
   `pnpm check`, or the narrowest equivalent the package exposes).
4. For a visual change, perform one focused rendered check at the affected
   viewport/state. Do not run the full E2E suite or repeat screenshot passes
   unless that check exposes a regression.
5. Do not run a repository-wide lint, production build, full E2E suite, branch
   workflow, PR, merge, bump, or release unless the user requested it or the
   change proves broader than the fast-lane criteria.
6. Start dev servers as persistent/background sessions and reuse an existing
   healthy preview. Do not leave a turn blocked on a foreground dev server.
7. If a targeted check fails, diagnose the cause before retrying. Do not cycle
   through speculative patches or repeated test runs.
8. Stop once the requested behavior, targeted check, typecheck, and (when
   applicable) single visual check pass. Report broader validation as not run
   by design.

Exit the fast lane only when evidence shows the change affects shared state,
data/schema, permissions, native behavior, build configuration, or multiple
user flows. State that scope expansion before doing the broader work.

1. Prefer the existing tests closest to the changed behavior.
2. Do not add tests when existing tests already prove the change.
3. Add a test only when existing tests cannot cover the changed behavior or the
   user explicitly requested tests.
4. New tests should cover at most the main path and one critical failure path.
5. Do not expect tests to prove completeness.
6. Do not backfill unrelated modules.
7. Do not introduce new test frameworks or infrastructure.
8. Do not write snapshot matrices, parameterized grids, or end-to-end suites
   unless the request requires them.
9. Do not test boundaries the current requirement did not ask for.
10. Do not let test volume justify additional abstraction.

Before adding a test, answer:

- Which acceptance criterion does it verify?
- Would existing tests miss this regression without it?
- Is the test simpler than the implementation it protects?

If test code becomes longer or more complex than the implementation, treat that
as an overengineering warning.

#### Before you finish

- No new dependencies or directory structures
- No leftover debug code

### What is Kore

Kore is an offline-first, Markdown-backed note-taking and agentic workspace built
with TypeScript, React, Rust, and Tauri. It originated from Reflect V2, but Kore
is the product and repository name; Reflect remains only in historical
upstream documentation and the Reflect V1 importer.

### Naming

Everything a user sees, types, pastes, or finds on disk is **Kore**:

- the repository, the `productName` in `apps/desktop/src-tauri/tauri.conf.json`
  and its overlays (the bundle is `Kore.app`; the flavors are Kore / Kore
  Beta / Kore Dev), the window title, the iOS home screen, the iCloud Drive
  folder, every permission prompt, the `kore` CLI and its `kore mcp` server,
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
only where it means that upstream app (the Reflect V1 importer, upstream docs
under `docs/upstream-*`) and in history (changelog, delivery log, STATE).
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

Drawn from the product docs — read these for deeper context:
[V1 Overview](docs/upstream-v1-overview.md) · [V2 Product Vision](docs/upstream-v2-product-vision.md) · [V2 Grounding Brief](docs/upstream-v2-grounding-brief.md) · [Indexing Strategy](docs/upstream-v2-indexing-strategy.md) · [Sync Strategy](docs/upstream-v2-sync-strategy.md)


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
- **Native first.** The products are the SwiftUI apps; the Tauri shell is kept for its users and as the behaviour spec. No Electron.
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
change that looks right but invents its own shape is rejected (Mario,
2026-11-24: "dobbiamo essere sempre fedeli al nostro design system e design
principles").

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
below ([Development workflow](#development-workflow)). These additional gates are what actually turn CI red:

- **Generated DB types.** After changing the SQLite schema
  (`crates/index-schema/`), run `pnpm --filter @kore/db db:codegen` and commit
  `packages/db/src/schema.gen.ts`. CI fails when it is stale.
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
  parity fixtures), and skips tests and the perf gate on PRs that touch only
  docs or the Native apps. The push to master repeats just those jobs; every
  night runs them all. When a
  crate starts reading a file outside its folder (`include_str!`, a fixture),
  add that path to its `RUST` pattern or its tests stop running on PRs.
- **WebKit runs on Linux for PRs** (`test webkit`, inside the Playwright
  image; bump its tag with the `playwright` dependency). A nightly run on master
  repeats it on macOS (`test webkit macOS`). A WebKit failure only on Linux is still
  a real failure to fix, not to skip.
- **Native tests run on two shared workflows**, `macos-native-proto.yml` and
  `ios-native-proto.yml`, on the owner branches. Use them from your branch,
  never a copy: GitHub runs five Mac jobs at once for the whole repo. Cheap
  checks run on Linux, then one Mac job builds the app once and tests it. A
  feature branch starts a run by hand and gets the smoke tests plus the ones
  its files point to (`scripts/native-ci-plan.mjs`):
  `gh api -X POST repos/mariomile/Kore/actions/workflows/macos-native-proto.yml/dispatches -f ref=<branch>`,
  with `-f 'inputs[flows]=<Class>'` to add some. Test what you changed, once,
  on the commit you hand over (Mario 2026-12-22); the full suite
  (`-f 'inputs[full]=true'`) runs once per release. The Mac owner branch
  always runs every flow, and only that green `mac (full)` job lets a DMG out.
  A Mac flow's notes go in `apps/macos-native/ci/seed-flows.py`.
- **The long Native runs start at night** (`native-nightly.yml`, on `master`):
  the Mac bench and the full iPhone pass, on the head of each owner branch.
- **Tauri retirement map.** The lint job runs
  `python3 scripts/tauri-retirement/inventory.py`: every Tauri command,
  route, setting, menu command, job, sidecar, deep link, CLI/MCP tool, Worker
  call and OS hook must sit in a capability of
  `scripts/tauri-retirement/map.json`, with its Native Mac and iPhone state.
  A Tauri change that adds one fails until you map it (`--unmapped` prints the
  lines). Each setting, page, command, link, chat tool and editor feature also
  gets its own line in `native`: where that app does it, or `gap: why`. Green
  takes tests that a release gate runs (rules: `native.py`).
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
- A code comment citing "Plan NN" points at that plan's design rationale in
  [docs/plans/](docs/plans/) — start at
  [docs/plans/00-overview.md](docs/plans/00-overview.md).
- Editor behavior (markdown round-tripping, keybindings, slash menus, wiki
  links, paste/drop) often bottoms out in Meowdown, a third-party editor
  (prosekit/meowdown) consumed as `@meowdown/core` / `@meowdown/react`. Kore
  does not own it and its maintainers won't change it for us (Mario,
  2026-11-08): build editor features as Kore ProseMirror plugins (like
  `apps/desktop/src/editor/link-card-plugin.ts`), and patch it in `patches/`
  only when no plugin can do the job.

### Agent workflow

- **[docs/STATE.md](docs/STATE.md) is the release log**, newest first: one
  entry per Tauri release with what shipped. The release step writes it;
  feature PRs leave it alone. Its older half keeps the Personal OS program
  history (Plans 25/26) for context.
- **Verify before answering.** When answering factual questions about what the code
  does, read the relevant source first and trace behavior to the final output. If
  you have not verified something, say so instead of guessing.
- **Plan proportionally.** For non-trivial, ambiguous, or high-risk changes, form a
  short plan before editing and ask for sign-off when the direction affects public
  APIs, migrations, release behavior, or broad UX. Simple localized fixes can
  proceed once the relevant context is understood.
- **Use a dedicated worktree or branch.** Check `git status` before editing and
  before staging. Preserve unrelated user changes; ask before publishing if the
  worktree is dirty, the PR scope is ambiguous, or staging would include changes
  you did not make.
- **Prefer the clean design.** Optimize for the correct open-source shape rather
  than the smallest diff. Avoid compatibility shims, dual paths, or legacy behavior
  unless the product/release context requires them.
- **Verify locally.** Run typecheck, lint, and targeted tests for the code you
  touched. If a required check cannot run, report the reason and the residual risk.
- **Publish completed work.** When a requested implementation is complete and
  verified, commit on your branch, push, open the PR, arm auto-merge (see
  [Team rules](#team-rules)), and follow CI and review comments until it
  merges.

### Heavy jobs on a Mac

Someone is working on the Mac your session runs on, and agent builds have
frozen it: ten simulators left booted for a day (2026-12-06), then six
`xcodebuild` runs at once (2026-12-07, load 853 on 12 cores). So on a Mac
every **heavy job** (a compile, a full check, a simulator run) goes through one
gate:

```bash
scripts/heavy xcodebuild test -scheme …
scripts/heavy cargo clippy --workspace --all-targets -- -D warnings
scripts/heavy pnpm tauri:ios:dev:sim
scripts/heavy pnpm check
```

The gate runs one heavy job at a time across every checkout and agent on the
machine, below the priority of the person's apps, and prints what it waits for
or why it refuses. Its limits are at the top of `scripts/heavy`. Three things
stay with you:

- **Queue heavy steps.** Sub-agents and worktrees share the one gate, so give
  them their heavy steps in sequence, and run in the background a job that may
  wait.
- **One simulator.** Use the booted one (`xcrun simctl list devices booted`),
  else boot the device your command names. When your run ends, shut down by
  UDID the one you booted.
- **Release the gate.** A dev session (`tauri dev`, `tauri ios dev`) holds it
  until it exits: stop the ones you started.

Claude Code is sent to the gate by the `PreToolUse` handlers in
`.claude/settings.json`: a new heavy command gets a handler there. The Claude
desktop app runs each session in a worktree but reads the handlers from the
main checkout (the folder the project was opened from), so they stop a bare
command only while that checkout is on a commit that has them. The rule holds
either way.

### Development workflow

Kore (Tauri), Kore Cloud and the `kore` CLI are developed on `master`: branch
from it and target it with PRs. Native work branches from its owner branch and
goes back to it (see [Where Kore is today](#where-kore-is-today)). Publishing
a Tauri build is a **bump** (see
[Cutting a Kore release (bump)](#cutting-a-kore-release-bump) below) — not the
upstream notarized `Release` workflow. See
[docs/macos-distribution.md](docs/macos-distribution.md) and
[docs/kore-apple-signing.md](docs/kore-apple-signing.md#publishing-a-kore-release).

PR titles must be conventional commits (`feat:` / `fix:` / `chore:` …, enforced by
CI). The title becomes the squash-commit message, and — for `feat`/`fix` — is the
user-facing changelog entry, so write it as behavior, not implementation. Do not
use `feat!:` or `BREAKING CHANGE:` footers; see [CONTRIBUTING.md](CONTRIBUTING.md).

The app version lives solely in `apps/desktop/package.json`. Feature PRs must not
touch it, the changelog (`apps/desktop/CHANGELOG.md`), or the manifest under
`.github/release-please/`. Those three move together, and only through the
Release PR — see below.

### Cutting a Kore release (bump)

When the user says **bump**, **fai bump**, or **fai partire il bump**, do this
and nothing else. Do not diagnose Apple signing secrets, wait on TestFlight, or
retry the notarized **Release** workflow.

1. Confirm the work to ship is already on `origin/master`.
2. Merge the open `chore: release X.Y.Z` PR — the one **Release PR**
   (`.github/workflows/release-please.yml`) keeps refreshed against `master`.
   Merging it *is* the bump: it sets `version` in `apps/desktop/package.json`,
   prepends `apps/desktop/CHANGELOG.md`, and advances
   `.github/release-please/manifest.stable.json`, all in one commit.
   `master` is protected: the Release PR merges only with the `all-green`
   check. release-please dispatches CI on the Release PR branch itself; if the
   PR shows no `all-green` run, start it by hand:
   `gh workflow run ci.yml --ref release-please--branches--master--components--kore-open`.

   Only when there is no Release PR (nothing since the last release carried a
   `feat:`/`fix:` title) bump by hand — and by hand means doing everything the
   Release PR does, in one commit: `version` in `apps/desktop/package.json`
   (patch by default), the matching `apps/desktop/CHANGELOG.md` entry, and
   `.github/release-please/manifest.stable.json`. Moving only the version is
   what produced the drift this procedure now guards against: versions
   published with no changelog entry, and a lagging manifest that makes the
   next Release PR re-list commits that already shipped.
   `release-please-workflow.test.mjs` fails CI when the three fall out of
   step.
   Then say what is in the build, for the people who install it: add
   `apps/desktop/release-notes/<version>.md` to master (a few short English
   bullets, behavior not PR jargon). The DMG release body, the updater's
   `latest.json` notes and TestFlight's "What to Test" all read it
   (`apps/desktop/scripts/release-notes.mjs`); without it they fall back to
   the version's CHANGELOG section.
3. Point the `release/dmg` branch at current `master`. It is a pointer, not
   history — `--force` is expected when previous pointer-retrigger commits
   sit on that branch:

   ```bash
   git fetch origin master
   git push --force origin origin/master:release/dmg
   ```

4. Watch the **Release DMG** workflow (`.github/workflows/release-dmg.yml`).
   That build creates the `v<version>` tag and publishes `Kore v<version>`
   (Apple Silicon DMG, Developer ID signed and notarized when the
   `APPLE_CERTIFICATE` secrets are set, plus updater `latest.json`); its
   `windows` job then adds the unsigned Windows x64 installer to the same
   release and `latest.json`. That is the bump; it is done when that run
   succeeds.

Publishing lives entirely in step 4. The Release PR workflow deliberately
creates no release and no tag (`skip-github-release`): when it also created
them, they landed as untagged, asset-less drafts the in-app updater could
resolve as "latest".

Do not run `pnpm release:macos` or wait for `.github/workflows/release.yml`
(signed + notarized macOS + TestFlight). That pipeline is a separate
upstream path this fork does not use for day-to-day publishes.

### Cutting a mobile bump (TestFlight)

When the user says **bump mobile** (or asks to ship the iPhone build), point
the `release/testflight` branch at current `master` — the same pointer
pattern as `release/dmg`:

```bash
git fetch origin master
git push --force origin origin/master:release/testflight
```

That fires the **TestFlight** workflow (`.github/workflows/testflight.yml`):
an iOS build on a macOS runner, uploaded to App Store Connect with an
App-Store-Connect export and a UTC-timestamp build number. It requires the
`APPLE_API_KEY`, `APPLE_API_ISSUER`, and `APPLE_API_KEY_CONTENT` repository
secrets (see docs/ios-testflight.md); the run fails on its first step,
naming the missing ones, when they are not configured. The desktop bump
never gates on this — mobile and desktop publish independently.

Daily loop:

1. Make your changes
2. Run typecheck (`pnpm typecheck`)
3. Run lint (`pnpm lint`) — fix any errors; `pnpm fix` auto-fixes where possible
4. Run specific tests for your changes (`pnpm test --run path/to/test`)

`pnpm check` runs typecheck + lint together. Run it before declaring any work done.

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
│   │                       #   `kore index` hosts the core's indexer on its own JS engine
│   ├── cloud/              # @kore/cloud — Kore Cloud, the always-on Worker (D1 + MCP + OAuth +
│   │                       #   app sync) that setup deploys to the user's own Cloudflare (Plan 34)
│   ├── extension/          # @kore/extension — Chrome MV3 capture extension (WXT; see its README)
│   ├── native-host/        # `kore-capture-host` — native-messaging spooler sidecar (Plan 11)
│   ├── ios-native/         # Kore Native for iPhone: only on claude/project-thread-8mb9ds
│   └── macos-native/       # Kore Native for Mac: only on claude/project-thread-95ndvb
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
  maintainers won't make changes for us (Mario, 2026-11-08). When investigating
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
# Kore day-to-day publish: bump via release/dmg (see "Cutting a Kore release" above).
# pnpm release:macos is the separate signed+notarized local path, not the bump.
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

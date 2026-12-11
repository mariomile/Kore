# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Read this first

See [AGENTS.md](AGENTS.md) for the full project overview, tech stack, repo layout,
common commands, testing setup, database tables, code conventions, and the
development cycle.

Read ALL of it before starting ANY work. This is VERY important. You must read
AGENTS.md in its entirety before continuing.

For work on the Personal OS program (roadmap slices, Plans 25/26), also read
[docs/STATE.md](docs/STATE.md) first and update it in the same session as any
work that moves the program.

Everything a user sees, types, pastes, or finds on disk is **Kore**: the `kore`
CLI and `kore mcp`, `$KORE_GRAPH`, the agent skills, `kore://` links, the
vault's `.kore/` directory, `*.kore.md` asset descriptions, the `kore/` config
dir, `kore.*` storage keys and `kore-asset://`. The old Reflect-era stored
names are migrated on first open; never write them again. **Reflect** (the
upstream project this repo forked from) survives only where it means that
upstream app (the Reflect V1 importer, upstream docs) and in history;
packages are `@kore/*`, crates `kore-*`. `pnpm lint:names` fails when a file
gains a new "reflect" name. The Apple identity is `app.kore.*`
(`iCloud.app.kore`, `group.app.kore`) and the keychain service is `"kore"`;
the old `app.lore.*` data folder and `"lore"` keychain entries are read as
migration fallbacks only. See AGENTS.md, Naming.

## Layering rules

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

## Design system: always, no exceptions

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

## Checks CI runs that the daily loop doesn't

`pnpm check` (typecheck + lint) plus targeted tests is the daily loop described
in AGENTS.md. These additional gates are what actually turn CI red:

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
  parity fixtures), and skips tests and the perf gate on docs-only PRs. When a
  crate starts reading a file outside its folder (`include_str!`, a fixture),
  add that path to its `RUST` pattern or its tests stop running on PRs.
- **WebKit runs on Linux for PRs** (`test webkit`, inside the Playwright
  image; bump its tag with the `playwright` dependency). Pushes to master also
  run it on macOS (`test webkit macOS`). A WebKit failure only on Linux is still
  a real failure to fix, not to skip.
- The eslint pass runs under `node --max-old-space-size=4096` deliberately — its
  type-aware rules peak just past the default heap on a stock runner, and
  without the flag the job dies with "JavaScript heap out of memory" instead of
  reporting a lint error. Keep the flag when touching those scripts.

## Guides for common changes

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

## Cutting a Kore release (bump)

When the user says **bump**, **fai bump**, or **fai partire il bump**, follow this
procedure. Do not diagnose Apple signing secrets, wait on TestFlight, or retry the
notarized **Release** workflow.

1. Confirm the work to ship is already on `origin/master`.
2. Merge the open `chore: release X.Y.Z` PR — the one **Release PR** kept
   refreshed against `master`. Merging it *is* the bump: it moves `version` in
   `apps/desktop/package.json`, the changelog, and the release-please manifest
   together. Only when there is no Release PR, do the same three edits by hand
   in one commit — `version` in `apps/desktop/package.json` (patch unless the
   user specifies otherwise), its `apps/desktop/CHANGELOG.md` entry, and
   `.github/release-please/manifest.stable.json`. Moving only the version fails
   CI. Feature PRs must not touch any of the three.
3. Point the `release/dmg` branch at current `master`. It is a pointer, not
   history — `--force` is expected when previous pointer-retrigger commits sit
   on that branch:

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
   succeeds. The Release PR workflow deliberately
   tags and publishes nothing.

Do not run `pnpm release:macos` or wait for `.github/workflows/release.yml`. See
[AGENTS.md — Cutting a Kore release (bump)](AGENTS.md#cutting-a-kore-release-bump)
for the same procedure.

**Bump mobile** (TestFlight): point `release/testflight` at master, the same
pointer gesture — `git push --force origin origin/master:release/testflight`.
Needs the `APPLE_API_KEY` / `APPLE_API_ISSUER` / `APPLE_API_KEY_CONTENT`
repository secrets; without them the run fails on its first step naming the
missing ones. See [AGENTS.md — Cutting a mobile bump](AGENTS.md#cutting-a-mobile-bump-testflight).

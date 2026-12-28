# Contributing to Kore

Thanks for helping build Kore. This is the short version; the full
contributor/agent guide lives in [AGENTS.md](AGENTS.md), and the architecture
decisions in
[docs/contributing/architecture-conventions.md](docs/contributing/architecture-conventions.md).

## Setup

```bash
pnpm install
pnpm tauri dev    # full desktop app (requires the Rust toolchain)
pnpm dev          # frontend only, no native shell
```

## Before you open a PR

```bash
pnpm typecheck
pnpm test --run <paths you touched>
pnpm lint

# If you touched Rust: stage the sidecars once per checkout first, or any
# cargo command that compiles the desktop crate fails in tauri-build.
pnpm --filter @kore/desktop sidecar
cargo test --workspace   # from the repo root (the Cargo workspace lives there)
```

The eslint pass runs through `node --max-old-space-size=4096` on purpose. Its
type-aware rules hold the whole program in memory and peak just past 2GB, which
is the default heap Node picks on a stock GitHub runner — without the flag the
lint job dies with "JavaScript heap out of memory" rather than reporting a lint
error. Keep the flag when touching those scripts.

## PR titles

PR titles must follow [Conventional Commits](https://www.conventionalcommits.org)
— CI enforces the format. The repo squash-merges, so your PR title becomes the
commit message and, for `feat`/`fix`, the user-facing changelog entry.

- `feat: …` — new behavior; bumps the minor version of the next release.
- `fix: …` — a fix; bumps the patch version of the next release.
- `docs:` / `chore:` / `ci:` / `test:` / `refactor:` / `build:` — no release,
  no changelog entry.
- Kore is an app, not a library: `feat!:` and `BREAKING CHANGE:` footers are
  not used (CI rejects `!`). Going 1.0 someday is a product decision: set a
  one-time `release-as` in `.github/release-please/config.stable.json` so the
  Release PR offers `1.0.0`, then drop it once that PR has merged.
- Write the title as user-visible behavior (`fix: keep the daily caret in view
  on long iOS notes`), not implementation detail.
- The changelog covers the whole repository except `docs/`, `fixtures/`,
  `.github/` and `apps/extension/` (`exclude-paths` in
  `.github/release-please/config.stable.json`): a `feat`/`fix` that touches
  only those paths ships with no changelog line.
- GitHub's Revert button writes `Revert "…"`; retitle it to `revert: …`.

A `fix` brings the check that would have caught the bug, the simplest that can:
a type, a lint rule (`scripts/check-*`), then a test. Add its line to
`scripts/past-bugs/` too. CI stops a `fix` with none, unless the PR body says why
on a line of its own: `No test: only a real keyboard shows it`.

## Where code goes

- **Business logic → `packages/core`.** No file/DB/AI logic in React
  components, hooks, or Tauri command handlers. Components call typed
  `@kore/core` bindings; Rust commands are thin wrappers over native
  primitives. Tiny dependency-free helpers shared across packages (ISO date
  math) live in `@kore/utils`.
- **Rust owns capabilities, TypeScript owns policy.** A Rust command never
  encodes a product rule beyond the primitive it exposes (e.g. the watcher
  emits events; *what* to reindex is decided in core).
- **`@kore/core` and `@kore/db` never import Tauri.** Native access goes
  through the injected bridge (`setBridge`); tests install fakes instead of
  module mocks.

## Conventions that are checked in review

- TypeScript: strict, no `any` (ever), zod at external boundaries,
  kebab-case filenames, one React component per file, named exports,
  explicit return types on public functions.
- Keep modules small and single-responsibility; extract logic from components
  into hooks or pure modules so it's testable without rendering.
- Document every public API with a doc comment that explains *why*, not what.
  Comments that restate the code get dropped in review.
- Tests are the behavioral documentation: cover the invariants of anything you
  add, colocated as `*.test.ts(x)` (TS) or `#[cfg(test)]` (Rust).

## Hard product rules

- Notes with `private: true` frontmatter must never reach an external service.
  Enforce at every call site.
- Markdown files are the source of truth; SQLite under `.kore/` is a
  rebuildable cache. Never make the index durable.
- No Kore-hosted APIs, no Electron, secrets only in the OS keychain.

## Guides

Step-by-step walkthroughs for the most common kinds of change:

- [Adding a native command](docs/contributing/adding-a-command.md) — the full
  Rust → bridge → zod → React path, with conventions and a checklist.
- [Adding a user setting](docs/contributing/adding-a-setting.md) — schema key,
  defaults-by-construction, the settings screen. (No Rust involved.)
- [Editor architecture](docs/contributing/editor-architecture.md) — the
  session/adapter split, the save loop, and where new editor code goes.

## "Plan NN" in comments?

"Plan NN" is the label of a past design; the comment itself carries the rule.

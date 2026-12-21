# CLAUDE.md

@AGENTS.md

[AGENTS.md](AGENTS.md), imported above, is the one guide for this repo, shared
with Codex and every other agent: change a rule there, never here. It opens
with where Kore is today, Mario's team rules and the Matt Pocock development
flow; read those three sections before any work.

Only Claude Code specifics live in this file:

- **Hooks** (`.claude/settings.json`): `SessionStart` installs
  `node_modules`; `PreToolUse` sends `xcodebuild`, `cargo build|check|clippy|test`,
  `pnpm tauri*` and `pnpm check` through `scripts/heavy` (AGENTS.md, Heavy
  jobs on a Mac). The Claude desktop app reads these hooks from the main
  checkout, not from the session's worktree.
- **Skills**: the `mattpocock-skills` plugin runs the development flow
  (`/ask-matt` routes); `anthropic-skills:thermo-nuclear-code-quality-review`
  runs before every PR.

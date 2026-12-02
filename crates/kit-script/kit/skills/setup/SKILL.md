---
name: setup
description: "Install or upgrade cyber-brain, the shared memory kit for a personal second brain, in a folder of Markdown files (empty or existing, with or without Obsidian or git). Use when the user says 'set up cyber-brain', 'make this folder my second brain', 'install the memory kit', 'upgrade cyber-brain'. Asks a few questions, writes AGENTS.md, the System/ folder, the skills and the nightly job, and verifies the result."
argument-hint: "[upgrade]"
---

# Setup

Make this folder a cyber-brain: one memory that every agent the user works with
reads and writes the same way. The contract is `SPEC.md` in the kit.

## 0. Find the kit

The kit is the folder that contains `scripts/brain.mjs`, `templates/` and
`SPEC.md`. Try, in order:
1. two levels above this skill's base directory (installed as a plugin);
2. `$CLAUDE_PLUGIN_ROOT`, if set;
3. otherwise clone it: `git clone --depth 1 https://github.com/mariomile/cyber-brain "$TMPDIR/cyber-brain"`.

Below, `KIT` is that folder. Check: `node "$KIT/scripts/brain.mjs" help`.
Node 18 or later is required; if `node` is missing, tell the user and stop.

## 1. Upgrade or install?

- `AGENTS.md` here already has `cyber_brain:` in its frontmatter, or the
  argument is `upgrade`: run `node "$KIT/scripts/brain.mjs" upgrade --root .`,
  then go to step 5.
- `AGENTS.md` exists without `cyber_brain:`: it is the user's. Read it, keep it,
  and after init move its content below the managed block of the new AGENTS.md
  (the part outside the markers belongs to the user).
- Otherwise: install.

## 2. Safety

If this is a git repository with a GitHub remote, check its visibility:
`gh repo view --json visibility -q .visibility`. If it is `PUBLIC`, stop and
tell the user: a second brain must live in a private repository. Continue only
after they make it private.

## 3. Ask, in one message

Ask these together, each with the default in brackets, and accept "defaults":
1. Your name, and the language you write notes in. [the name you know, en]
2. Which agents will use this brain? Claude Code, Codex, Cursor, Exo, Hermes or
   Grok bots with a computer, others. [claude-code]
3. Do you keep daily notes? If yes, where and with what file name.
   [no; with Obsidian, read `.obsidian/daily-notes.json`]
4. Should this folder be versioned with git, and should a GitHub Action run the
   nightly consolidation? [git yes; the Action yes when there is a GitHub remote]
5. In a few lines: who you are, how you like to work, what matters right now.
   [skip]
6. Will an agent without access to files use this brain, such as Grok or ChatGPT
   in a chat? [no] If yes, tell them the MCP bridge is an optional add-on in the
   kit's `mcp/` folder and point them to its README; do not set it up now.

Existing content: if the folder already has notes, list its top-level folders
and propose the `content:` mapping (projects, people, companies, knowledge,
sources) to existing folders instead of creating new ones.

## 4. Install

```bash
node "$KIT/scripts/brain.mjs" init --target . \
  --owner "<name>" --language <code> --agents <slug1,slug2> \
  [--writers inbox|direct] [--git false] [--daily "<pattern>"] [--daily-runs] [--github]
```
- `--writers`: leave it out. With git and more than one agent, memory written
  during the day waits in per-agent transit files and `dream` places it at
  night (`inbox`); otherwise it lands in its note at once (`direct`). Agents
  use the same commands either way.
- `--daily`: a path pattern with `YYYY`, `MM`, `DD`, for example
  `Journal/Daily/DD-MM-YYYY.md`.
- `--daily-runs`: leave it out. Agents then never write in the daily notes and
  each session leaves an episode instead. Pass it only if the user wants a
  one-line summary of every agent run in their daily note too.
- `--github`: copies the nightly workflow into `.github/workflows/`.

Then, by hand:
- If the user mapped existing folders, edit `content:` in the frontmatter of
  `AGENTS.md`, and remove the default empty folders that init created and are
  not used.
- Write the answer to question 5 into `System/identity/USER.md` (who they are,
  how they work) and `System/identity/NOW.md` (what matters now), replacing the
  placeholder lines. Stay under 2000 and 1500 characters.
- Seed `System/evals/memory.jsonl` with three cases from the answers, one per
  line, for example:
  `{"id":"owner-name","question":"What is the owner's name?","must":["<name>"],"must_not":[],"source":"System/identity/USER.md"}`

## 5. Verify

```bash
node System/scripts/brain.mjs check
ls -la .claude/skills .agents/skills
```
The check must show 0 errors and no placeholder warning: replace the
placeholder text in USER.md and NOW.md. If `claude` or `codex` is on this
machine, run `node System/scripts/brain.mjs eval` once: the three seeded
questions must pass.

## 6. Commit and explain

If git is on: `git init` when needed, then add the kit files by explicit path
(`AGENTS.md CLAUDE.md .gitignore System _inbox .github` and the content folders
created), commit `cyber-brain: setup v<version>`, and push if there is a remote.

If the GitHub Action was installed, tell the user to add one repository secret,
`CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`) or `ANTHROPIC_API_KEY`,
in Settings, Secrets and variables, Actions. Without it the nightly dream fails.

Log the setup:
```bash
node System/scripts/brain.mjs log --agent <your-slug> --skill setup \
  --summary "cyber-brain <version> installed: <agents>, writers <mode>, git <on/off>"
```

Close with five lines for the user:
1. `AGENTS.md` is the entry point every agent reads.
2. Say "remember ..." or just work: agents store what matters, with receipts in `System/runs/`.
3. Drop anything into `_inbox/`; `dream` files it overnight.
4. Other agents: Codex reads `AGENTS.md` by itself; for a bot, put "read AGENTS.md first" in its instructions.
5. Run `dream` by hand any time, and `setup upgrade` when the kit updates.

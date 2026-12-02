---
name: dream
description: "The nightly consolidation of a cyber-brain folder. Use when run on a schedule, or when the user says 'dream', 'consolidate', 'clean up the brain', 'tidy the notes'. Triages _inbox/, places every agent's queued memory, merges duplicates, archives closed loops, links new notes into the graph, fixes identity drift, rebuilds the index and checks formats. Works alone, never deletes, logs every move."
argument-hint: "[days for the graph pass, default 1; 7 on Sundays]"
---

# Dream

Turn the day's captures into ordered memory: every piece of information in one
note, the right one, linked to what surrounds it. Work alone, without asking.
The safety net is the archive (nothing is deleted), the receipts and the commits.

`B` is `node System/scripts/brain.mjs`. Your agent slug is `dream`; add
`--by schedule` when scheduled, `--by user` when asked. Pass `--now` on every
`remember`: dream writes into the notes, it never queues.

## 1. Start

`B check` for the starting state. With git and a remote: `git pull --rebase`.

## 2. Place the queued memory

1. `B apply-transit --by <schedule|user>` places every queued fact and block
   that already names its note, closing replaced facts and dropping entries
   matched by `System/memory/exclusions.md`. It prints what is left.
2. Read `System/memory/exclusions.md`. For each entry left in
   `System/memory/inbox/*/*.md` (`-> ?`, or a kind the script does not place):
   - if it matches an exclusion, drop it without saving;
   - find or create its home and write it with `B remember --agent dream --now ...`
     (or `loop open`, `decision new`), keeping its source and original `--since` date;
   - already present, noise, or superseded: drop it.
   Then delete the entry's line from the transit file. A transit file that ends
   empty keeps only its heading.
3. **Identity drift:** read `NOW.md` and `USER.md`. A line that today's facts
   contradict (a moved deadline, a changed role) gets replaced with
   `B remember --agent dream --now --kind block --target NOW --replaces "..." --text "..."`.

## 3. Triage `_inbox/`

For each file in `_inbox/` (skip `.gitkeep`): a note about a person, company,
project, source or topic moves into its `content` folder with a `description:`
in its frontmatter; a commitment becomes `B loop open`; a note on a subject that
already has one is merged into it as new lines, and the inbox file moves to
`System/archive/_inbox/`. If you cannot tell where it goes, leave it and say so.

## 4. Graph

Notes in the `content` folders changed in the last N days (1 by default, 7 on
Sundays: `date +%A`):
`git log --since="N days ago" --name-only --pretty=format: -- '*.md' | sort -u`
(without git: `find . -name '*.md' -mtime -N -not -path './System/*' -not -path './.*'`).
- **Duplicate of an older note:** merge its unique lines into the canonical one
  (the older, more linked one), move the duplicate to `System/archive/<same path>`,
  fix the links that pointed to it.
- **Orphan:** link it from the most related note; turn unlinked mentions of
  existing note names into links.
- **Duplicate lines** inside a note touched today: keep one.
- **Missing `description:`:** add it. Never change other keys the user set.

Never merge, move or rewrite daily notes, episodes (`System/memory/episodes/`), or text the user wrote. Never touch
`System/archive/` except to move things in.

## 5. Loops, index, checks

- Every `status: closed` block in `System/memory/loops.md`: append it to
  `System/archive/memory/loops.md` (create it with a `description:`), remove it
  from `loops.md`.
- `B index`, then `B check`. Fix what is safe to fix; leave the rest in the report.

## 6. Log, commit, final line

The `remember`, `loop` and `apply-transit` commands already logged and committed
their writes. For your own edits (moves, merges, links, loops archived, index),
and only once every edit has succeeded, one record and one commit:
```bash
B log --agent dream --skill dream --by schedule \
  --summary "<inbox triaged, entries placed, duplicates merged, links added, loops archived, check result>" \
  --write "<path> | <before> | <after>" ...
```
With git: commit those files by explicit path (never `git add -A` or `.`), then
push if a remote exists.

Finish with one line, the same summary. Nothing to do and the check clean:
say only "nothing to consolidate, check clean".

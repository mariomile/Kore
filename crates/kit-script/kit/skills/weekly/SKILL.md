---
name: weekly
description: "The weekly memory review of a cyber-brain folder. Use on the weekly schedule or when the user asks for 'weekly', 'review the memory', 'memory health'. Rebuilds USER.md from the week's observations, proposes splits for files over their limit, asks the user how to close overdue loops, and names workflows that deserve a skill. Writes one review note and logs the run."
---

# Weekly

A short, honest picture of the memory's health, and the profile of the user
rebuilt from what agents observed. Read `AGENTS.md` frontmatter first.

## 1. Rebuild the user profile

1. Read `System/identity/USER.md` and every line of
   `System/identity/observations.md`.
2. Rewrite `USER.md` as a profile under 2000 characters: who the user is, how
   they think and decide, how they want to be addressed, what they dislike.
   Newer observations win over older ones; an observation repeated by several
   agents weighs more than a single one.
3. Keep anything in USER.md that no observation contradicts. Never invent a trait
   no observation supports.
4. Keep the frontmatter. Do not edit `observations.md`.

## 2. Health

```bash
node System/scripts/brain.mjs check --json
```
From the report and the files, collect:
- **Over the limit:** every file over its limit, with a proposed split (which
  sections become which new note). Propose, do not split: the owner of the file
  decides.
- **Loops:** loops whose `resurface` date has passed, loops with
  `status: waiting-user`, loops with no change in 30 days.
- **Transit left behind:** entries older than 3 days that `dream` could not place.
- **Errors in the check** that `dream` did not fix.

### Closing overdue loops

The weekly asks, the user decides. For every loop whose `resurface` date has
passed, write one line: the loop, what you found about it in the notes, and a
proposed outcome (close with a result, move to a date, keep). Number the lines.
Put the whole list in the message to the user, not only in the review note, and ask
which to apply. Apply only
what they answer, with `brain.mjs loop close` or `loop update` (without the
script, edit `System/memory/loops.md` and log it). An unanswered loop stays open
and comes back next week.

## 3. Eval

If `claude` or `codex` is available here, run `node System/scripts/brain.mjs eval`
(add `--runtime claude,codex` when both are). It asks the questions in
`System/evals/memory.jsonl` cold and writes `System/evals/results-<date>.md`.
Report the score and every failed question. Skip it in a GitHub Action.

## 4. Candidate skills

Look at the week's run log (`System/runs/<this month>.md`, and last month's if
the week crosses it) and the notes changed this week. A workflow that happened at
least twice, with similar steps, and has no skill in `System/skills/` is a
candidate. Name it and say in one line what it would do. Do not create it: the
user runs `learn`.

## 5. Write the review

Create or update `Journal/Weekly/YYYY-Www.md` if a `Journal/` folder exists,
otherwise `System/reviews/YYYY-Www.md` (with a `description:` line). Sections:
`## Profile` (what changed in USER.md, in one or two lines), `## Over the limit`,
`## Loops` (with the numbered proposals), `## Transit`, `## Check`, `## Eval`, `## Candidate skills`. Short lines, links to
every file named.

## 6. Log and commit

```bash
node System/scripts/brain.mjs log --agent weekly --skill weekly --by schedule \
  --summary "<profile updated or not; N files over limit; N loops due; N candidate skills>" \
  --write "System/identity/USER.md | <old line or (none)> | <new line or (none)>" ...
```
For USER.md, one `--write` per changed line is enough; for the review note,
`(new file)` as before. Commit by explicit path when `git: true`.

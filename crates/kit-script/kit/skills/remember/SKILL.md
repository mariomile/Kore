---
name: remember
description: "Use when something comes up that will matter later in a cyber-brain folder: a fact about a person, company, project or topic; a commitment or 'remind me'; a decision with options; a preference or habit of the user; a lesson for yourself; a change in priorities. Also at the end of every working session, to write its episode. You decide what to keep and where; the brain script writes it in the right format, logs the receipt and commits."
---

# Remember

You decide **what** to keep and **where**. The script writes it, in the exact
format, with the receipt and the commit. Never hand-write memory formats.

`B` below is `node System/scripts/brain.mjs` (with another `paths.system`, adjust).
Your `--agent` slug names your runtime: `claude-code`, `codex`, `exo`, or the
bot's name. If it is not in the `agents:` list of `AGENTS.md`, add it.

## 1. Worth keeping?

Keep it if a future session would otherwise ask the user again or get it wrong.
Skip it if it is already in the brain (`B facts "<words>"`, or grep), if it
matches `System/memory/exclusions.md`, if it only matters to this conversation,
or if it is a secret of any kind. Secrets and exclusions are refused by the
script anyway: tell the user they are not stored.

## 2. One command per item

| It is | Command |
|---|---|
| a fact about a person, company, project, topic | `B remember --agent <you> --text "<fact>" --target <Folder/Note.md> --source "<where from>" [--since YYYY-MM-DD]` |
| a fact that replaces an older one | add `--replaces "<words of the old line>"` |
| about the user: preference, habit, way of deciding | `B remember --agent <you> --kind observation --text "..." --source "..." [--since YYYY-MM-DD]` |
| a change to priorities | `B remember --agent <you> --kind block --target NOW --text "<new line>" --replaces "<old line words>" --source "..."` |
| a lesson for yourself | `B remember --agent <you> --kind lesson --text "..." [--replaces "<older lesson>"]` |
| a commitment, follow-up, "remind me" | `B loop open --agent <you> --title "<what, owed by whom>" [--due "<date>"] [--owner user] --context "<the user's words>"` |
| progress on a commitment | `B loop update --agent <you> --id <loop-id> --state "<one line>" [--status waiting-user]` |
| a commitment done or dropped | `B loop close --agent <you> --id <loop-id> --outcome "<what happened>"` |
| a choice with options and trade-offs | `B decision new --agent <you> --title "..." --description "<what it decides; when to open it>" --options "..." --decision "..." --tradeoffs "..." [--context "..."]` |
| something the user asks to forget or never store | `B forget --agent <you> --text "<topic or phrase>" [--target <file>] [--reason "<why>"]` |
| a workflow done twice | tell the user to run `learn` |

Rules of thumb:
- **Targets** are notes under the `content` folders of `AGENTS.md`
  (`Projects/Atlas.md`, `People/Ana Neri.md`). A missing note is created. No
  obvious home: leave `--target` out and the fact waits for `dream`.
- **Check NOW and USER:** if an item makes a line there wrong (a moved
  deadline, a new focus), also send a `block` for it.
- **Confirmed date ≠ save date:** pass `--since` with the date the fact was
  actually confirmed (especially when migrating from another tool). A date
  without a year becomes the next occurrence for deadlines and the last one for
  `--since`; the script prints how it read it. Repeat that reading to the user.
- **Owner** of a loop is whoever must act: `user` for the user's promises.
- Several facts from one message: one command each.

Whether a fact lands in its note now or waits in your transit file for tonight's
`dream` is decided by the brain's configuration, not by you. The user's
explicit "update NOW now" wins: add `--now`.

## 3. End the session with one episode

When you finish a session that changed something in this folder or taught you
something, write its episode. One per session, not per edit:

```
B episode --agent <you> --title "<what the session did, a few words>" \
  --summary "<two or three sentences: what happened, what was agreed>" \
  --fact "<fact> -> <Folder/Note.md>" --fact "<fact> -> <Folder/Note.md>" \
  [--next "<what is left to do>"]... [--touched <Folder/Note.md>]
```

- Each `--fact` is a `remember` with the episode as its source: the same
  rules apply (worth keeping, not a secret, not excluded). Facts you already
  stored with `remember` during the session need no repeat: the episode picks
  up your earlier runs by itself.
- `--next` is the hand-off: one per thing left undone, worded so another
  agent can continue without you. The next session's brief shows it first.
- `--touched` names notes you edited by hand, so the episode links them.
- The summary is yours, in two or three sentences. Never paste the transcript.
- Never write in the daily notes: they belong to the user.
- If the user says an episode is wrong: `B undo --agent <you> --episode <path>`
  reverts everything it wrote and archives it.

## 4. Tell the user

One line: what you kept and where (the script's output says it). Do not ask
permission for routine memory writes: the receipt is the review.

---
name: recall
description: "Use before answering about anything that may already be known in a cyber-brain folder: a person, company, project, past decision, commitment, the user's preferences, 'what do we know about', 'what did we decide', 'where were we', 'what is true now about'. Searches the brain first, answers with sources, separates what is true now from what was true before, and names the gaps."
---

# Recall

Answer from the brain before anything else, with a source for every claim.
Never fill a gap with something plausible: name it.

## 1. Look, in this order

1. **The brief:** `node System/scripts/brain.mjs brief "<key words>"` gives the
   last session on those words (with what it left to do), NOW, USER, and the
   loops, decisions, notes and facts on them. For "where were we" it is usually the whole answer.
2. **Facts true now:**
   ```bash
   node System/scripts/brain.mjs facts "<key words>"
   node System/scripts/brain.mjs facts "<key words>" --at 2026-03-01   # what was true then
   ```
3. **The entity note:** the note named after the person, company, project or
   topic, under the `content` folders in `AGENTS.md`. Follow its links one hop.
4. **Decisions:** `System/memory/decisions/`. Prefer `status: accepted`; read a
   `superseded` one only when the history is the question.
5. **Commitments:** `System/memory/loops.md` blocks whose title matches.
6. **The user:** `System/identity/observations.md` for a specific preference.
7. **Everything else:** `grep -rn -i "<term>" --include=*.md .` and
   `System/index.md` for system files.
8. **Not yet consolidated:** `System/memory/inbox/*/` (today's transit from other
   agents). Treat it as fresh but unreviewed.

Skip `System/archive/` unless the user asks about the past.

## 2. Answer

- The answer first, in one to three lines. Then the details, each with its
  source as a link to the note (and the `since` date for a fact).
- **Now versus before:** when a fact line has `was:` or there is a closed one,
  say what is true now and what it replaced, with dates.
- **Conflicts:** give both sources and which one wins. The more recent dated
  fact wins over the older; a note the user wrote wins over an agent's line.
  Then write the conflict down with `remember` so the next agent does not hit it.
- **Gaps:** say exactly what is missing. Look outside the brain (connected
  tools, the web) only after the brain, and say which source each claim came from.

## 3. After

If the answer taught something that will matter again (you resolved a conflict,
found a fact elsewhere), use `remember`. Recall itself writes nothing and logs
nothing.

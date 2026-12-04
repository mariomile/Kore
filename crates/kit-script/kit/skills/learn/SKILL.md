---
name: learn
description: "Turn the current session into a reusable skill in a cyber-brain folder, with the user's corrections recorded as mistakes not to repeat. Use only when the user asks: 'learn this', 'make this a skill', 'remember how to do this', '/learn'. Updates an existing skill instead of creating a duplicate."
argument-hint: "[skill name]"
---

# Learn

A workflow done once with the user should not need explaining twice. A
correction the user gave today must not come back tomorrow.

## 1. Look back on the session

Write down, for yourself:
- **Goal:** what the user wanted, in one line.
- **Steps that worked,** in order, with the exact commands, files and tools.
- **The user's corrections,** in their words where possible, with today's date.
  These matter most.
- **Mistakes** you made and how to recognize them early.
- **The final check** that proved the work was done.

## 2. Find the right skill

Read the `description:` of every `System/skills/*/SKILL.md`. If one already
covers this workflow, update it. Create a new one only when none fits. Never
change the kit's own skills (`setup`, `recall`, `remember`, `dream`, `weekly`,
`learn`): they are overwritten on upgrade. A variation of one of them becomes a
new skill of the user's.

## 3. Write it

`System/skills/<name>/SKILL.md`, name in kebab-case English:

```markdown
---
name: <name>
description: "<when to use it, with the words the user would say; what it produces>"
---

# <Title>

<one paragraph: what this does and why>

## Procedure
1. ...

## Mistakes already made
- YYYY-MM-DD: <the correction, in the user's words> -> <what to do instead>

## Check
- <how to prove it is done>
```

Procedures only. Facts about people and projects stay in their notes, and no
secrets ever go into a skill.

## 4. Make it discoverable and log it

```bash
node System/scripts/brain.mjs link-skills
node System/scripts/brain.mjs index
node System/scripts/brain.mjs log --agent <your-slug> --skill learn \
  --summary "learned <name> from the session of YYYY-MM-DD" \
  --write "System/skills/<name>/SKILL.md | (new file) | # <Title>"
```

When a correction concerns a fact or a rule rather than a procedure, also add a
case to `System/evals/memory.jsonl`, which `brain.mjs eval` asks every agent:
`{"id":"<slug>","question":"<question>","must":["<keyword>"],"must_not":["<wrong keyword>"],"source":"<note>"}`

Commit the skill, the index and the eval file by explicit path when `git: true`.
Tell the user the skill name and that it is active from the next session.

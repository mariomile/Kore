# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase.

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root.
- **`docs/decisions/`**: Kore's ADRs (`NNNN-<slug>.md`). Read the ones that touch the area you're about to work in. Design rationale behind a "Plan NN" comment is in `docs/plans/` (start at `docs/plans/00-overview.md`).

If any of these files don't exist, **proceed silently**. Don't flag their absence; don't suggest creating them upfront. The `/domain-modeling` skill (reached via `/grill-with-docs` and `/improve-codebase-architecture`) creates them lazily when terms or decisions actually get resolved.

## File structure

Kore's layout:

```
/
├── GLOSSARY.md
├── docs/decisions/
│   ├── 0001-raw-sql-writes-over-ipc.md
│   └── …
└── apps/, packages/, crates/
```

Kore is single-context: one glossary for every app, Native included.

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Flag ADR conflicts

If your output contradicts an existing ADR, surface it explicitly rather than silently overriding:

> _Contradicts ADR-0006 (personal OS boundaries), but worth reopening because…_

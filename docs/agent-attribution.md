# Agent attribution

Every client shows who changed a note and why the same way: the Mac app
(Tauri), the Tauri iPhone app, Kore Native, the `kore` CLI and Kore Cloud.
This page is the shared contract. Plan 33 (trust and structure) is the
design rationale; agent ink is the UI that reads it.

## What an agent says when it writes

Every note-write tool takes an optional `why`: one short sentence on why
the agent is making the change, in the user's language.

- Kore Cloud's MCP (`append_to_note`, `edit_note`, `create_note`,
  `set_properties`).
- `kore mcp` (every tool that is not read-only). `kore mcp` hands it to the
  subcommand as a hidden `--why=<text>` flag.

A reason is stored as one line: whitespace collapsed, trimmed, at most 280
characters. A blank reason is no reason.

## Where it is kept

### Kore Cloud (Worker 0.8.3+)

Each row of `notes` keeps who made its latest write and why:

| column       | meaning                                                    |
| ------------ | ---------------------------------------------------------- |
| `author`     | the agent's name as approved at consent; `NULL` = the owner |
| `why`        | the reason that write gave; `NULL` when none               |
| `updated_at` | when it was written (ISO 8601)                             |
| `version`    | the note's write counter                                   |
| `seq`        | the vault-wide write order                                 |

The change feed (`GET /sync/changes?since=&limit=`) returns every field
for each entry:

```json
{ "path": "daily/2026-12-10.md", "source": "…", "version": 7, "seq": 812,
  "updatedAt": "2026-12-10T09:41:00.000Z", "author": "Claude", "why": "Logged the call" }
```

A device names the agent behind a write it pushes, with the `author` and
`why` of that write in `POST /sync/push` (Worker 0.26.0+). The Mac does it for
the agents that work on its files; a write that names none is the owner's.

`why` is absent from Workers before 0.8.3: read it as `null`. History
(`/sync/history`) keeps each earlier version's `author`, `why` and times.

`GET /sync/activity?by=agents|owner&limit=&after=` lists the writes across all
notes, newest first, a page at a time and without texts;
`GET /sync/activity/texts?path=&version=` gives the texts around one of them
(Worker 0.26.0+). A page reads about as many rows as it returns, off the
`notes_writer` and `note_versions_writer` indexes. A memory's run logs are not
in it, nor is a note that became private.

D1 cost: `why` is one more column on rows the feed already reads, so it
adds no rows read. The column is added once per Worker isolate by
`ALTER TABLE notes ADD COLUMN why TEXT` (a "duplicate column" error means
it is there).

### Git backup (the Mac)

An agent's writes are committed on their own, authored by the agent, before
the owner's regular commit:

```
Update notes

Kore-Agent: Claude
Kore-Why: Logged the call
```

- Author: the agent's display name and `<slug>@agents.kore`, resolved by
  `kore-note-policy`'s `agent_identity` (one rule for the CLI and the app).
- One commit per agent and reason; `Kore-Why` only when the agent gave one.
- Writes reach the commit through the journal `.kore/agent-writes.jsonl`,
  one JSON object per line: `{ "at", "agent", "email", "path", "why"? }`.
  `kore mcp` appends to it for local agents; the Mac appends for the agents'
  writes it pulls from Kore Cloud, just before writing them to disk.

## Reading it back: agent ink

- **A run** (sitting) is one agent's consecutive writes with no gap over 30
  minutes (`SITTING_GAP_MS`).
- **Inked**: a run that ended in the last 24 hours (`AGENT_INK_WINDOW_MS`)
  and that this device has not kept.
- **Away**: the inked runs that started after the owner's last write. Today
  sums them up ("Claude edited 3 notes and added 1.").
- **Keep** is per device. The Mac keeps run ids in localStorage
  `kore.agentInk.kept` (a run's id is its newest commit). A client without
  git names a run `cloud:<agent>:<seq of its first write>`.
- **Undo** puts back the text from before the run.
- **Why** shows the reasons the run's writes gave, joined with ` · `.

### On a client without git (Kore Native)

The change feed carries everything a run needs. When a pulled entry has an
`author`:

1. Before writing it, keep the note's previous local text: the lines the
   new text adds over it are the agent's lines (for the line marks), and
   that previous text is what Undo restores.
2. Group entries into runs by `author` and `updatedAt` with the 30-minute
   gap, and carry each entry's `why`.
3. Ink, keep and sum up exactly as above.

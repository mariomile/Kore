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

`why` is absent from Workers before 0.8.3: read it as `null`. History
(`/sync/history`) keeps each earlier version's `author` and times, not its
`why` (yet).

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
- **Undo** takes the run out and keeps what the owner wrote since: Kore Native by
  `NoteUndo` (his line alone where both changed one; a note it cannot take apart is
  left as it is), and says how many of his lines stayed.
- **Why** shows the reasons the run's writes gave, joined with ` · `.
- **The mark** (Kore Native): lines in a row by one agent wear one, its logo in
  the text's quiet ink after the first of them, with no colour behind the words
  and no text moved for it. Opened, it says who and when, offers Keep, Undo and
  Why, and leaves lit only the lines its Undo takes back. On the iPhone a tap
  opens it as a bar at the page's foot, and holding a line names its writer; on
  the Mac it opens under the pointer, and resting on any of those lines names
  the writer. Once a run is no longer inked the mark goes, or, with Show who
  wrote each line, stays and says only who and when.
- Kore Native for Mac reads both: this history (`AgentCommits.week`) and the
  change feed below. A commit of writes it pulled itself is not counted again
  (`AgentInk.merged`). It commits an agent's notes two seconds after a write,
  so that what the owner types next is not in the agent's commit.

### On a client without git (Kore Native)

The change feed carries everything a run needs. When a pulled entry has an
`author`:

1. Before writing it, keep the note's previous local text: the lines the
   new text adds over it are the agent's lines (for the line marks), and
   that previous text is what Undo restores.
2. Group entries into runs by `author` and `updatedAt` with the 30-minute
   gap, and carry each entry's `why`.
3. Ink, keep and sum up exactly as above.

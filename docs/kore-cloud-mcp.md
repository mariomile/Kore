# Kore Cloud's MCP: what an answer promises

For whoever connects an agent to Kore Cloud, or looks into a call that went
wrong. The tools describe themselves; this page holds what is true of all of
them.

## Where a write is, and when

- **In the vault.** A write that answers `applied` is committed in the user's
  own database, with the note's new `revision` and a receipt, in one
  transaction. A note is never half written.
- **In search.** The same transaction updates the search index, so the next
  `search` finds it.
- **On the Mac and the iPhone.** The apps pull it on their next sync: at once
  when they are open, otherwise when the system lets them run. No answer says
  that a device has it; `tool_stats` tells how long it usually takes.

A `revision` counts the writes to one note at one path. Pass it back as
`expected_revision` and the write is refused if anyone changed the note since.
Each path counts for itself: the revision of one says nothing about another,
not even the path a note was moved from.

## When an answer is an error, or never comes

Every call has an id, such as `op_0my61lec9…`. A write says it as its
`operation_id`, whether it went in or broke; a read that breaks says it as
`request_id`. The Worker's logs name the same id, with the tool and what broke.

1. **You have an `operation_id`, or gave the call an `idempotency_key`:** ask
   `get_operation_status`. `applied` comes with the first answer; `not_found`
   means nothing went in so far.
2. **Repeat the call with the same key.** It is written once, however often it
   is sent. Without a key, read the note first.
3. **`-32603`** means that Kore Cloud could not open the vault: nothing was
   written, and the same call may work now. When the message speaks of the
   day's allowance, it works again tomorrow.
4. **It keeps failing:** the owner of the Cloudflare account makes the call
   again with the Worker's live logs open, or turns on Workers Logs first, and
   finds the id there. Cloudflare keeps no logs until they are turned on.

The codes tell what to do next: `OUTCOME_UNKNOWN` is the only one after which
something may have been written; `TEMPORARY` and `CONTENDED` are worth another
try now, `ALLOWANCE` tomorrow; with the others the same call fails again.

## What is counted

Kore Cloud counts, in the user's own database, how many calls each tool had a
day, how they ended, how long they took and how many characters went each way.
It keeps no text, no names of notes or agents and no time of a single call, and
drops a day after 30. `tool_stats` answers with these numbers.

- A batch that was carried through counts as `ok`, whatever became of its
  operations: those that ran are counted by themselves, under `in_batches`.
- `to_devices` times each note an agent changed until a device pulls it, once
  per device; a note relinked by a move is one of them. Imports from X, Readwise and Granola are left out, and so are notes
  older than a day, which waited for the device.

A call that Cloudflare cuts off, or that finds the database away, is not
counted: there is nowhere to count it. The logs have the second kind.

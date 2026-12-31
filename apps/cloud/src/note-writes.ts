import type { Caller } from './caller'
import { OwnWrites } from './own-writes'
import { noteWriteEntry, type NoteWrite } from './cyber-brain-runs'
import { isNotePath } from './note'
import { guardSource } from './note-guard'
import { sameTitle } from './note-links'
import { commitCall } from './operations'
import type { NoteStore, StoredNote, WritePrecondition } from './store'
import { ToolError } from './tool-error'

/** How an agent's tool call finds a note and writes to it, shared by every tool. */

/** How many times a structural write rereads and reapplies after losing a race. */
const WRITE_ATTEMPTS = 3

/** The live note a date or a path (with or without `.md`) names, or null. */
async function noteAt(store: NoteStore, ref: string): Promise<StoredNote | null> {
  if (/^\d{4}-\d{2}-\d{2}$/.test(ref)) {
    const daily = await store.byDaily(ref)
    if (daily !== null) {
      return daily
    }
  }
  const path = ref.endsWith('.md') ? ref : `${ref}.md`
  // An agent may hold the path of a copy that `retireCopies` took away.
  return isNotePath(path)
    ? ((await store.get(path)) ?? (await store.get(path.normalize('NFC'))))
    : null
}

async function noteTitled(store: NoteStore, ref: string): Promise<StoredNote> {
  const titled = await store.byTitle(ref)
  if (titled === null) {
    throw new ToolError(`No note matches "${ref}". Search for it first.`, 'NOT_FOUND')
  }
  return titled
}

/** A date, a path (with or without `.md`), or a title → the live note; the newest of several with one title. */
export async function resolveNote(store: NoteStore, reference: string): Promise<StoredNote> {
  const ref = reference.trim()
  return (await noteAt(store, ref)) ?? (await noteTitled(store, ref))
}

/** {@link resolveNote} for a write, which may not guess: a title that several notes have is refused. */
export async function resolveNoteToWrite(store: NoteStore, reference: string): Promise<StoredNote> {
  const ref = reference.trim()
  const exact = await noteAt(store, ref)
  if (exact !== null) {
    return exact
  }
  const titled = await noteTitled(store, ref)
  const { sameTitle: others = [] } = await sameTitle(store, titled)
  if (others.length > 0) {
    const paths = [titled.path, ...others]
    throw new ToolError(
      `Several notes are titled "${ref}": ${paths.join(', ')}. Nothing was written: pass the path of the one you mean.`,
      'AMBIGUOUS_TITLE',
      { paths },
    )
  }
  return titled
}

/** What a write did to the note, for its run record: everything but where the note is. */
export type NoteChange = NoteWrite extends infer Write
  ? Write extends NoteWrite
    ? Omit<Write, 'path' | 'title'>
    : never
  : never

/** One attempt of {@link rewrite}: the note's next text, what changed, and the tool's answer. */
export interface NoteEdit<Result> {
  readonly source: string
  /** For the run record. */
  readonly change: NoteChange
  readonly result: Result
  /** Other notes the edit was worked out from: a change in one makes it start over. */
  readonly basedOn?: readonly WritePrecondition[]
}

/** Which note to rewrite, and the revision the caller read it at, if it said. */
export interface NoteTarget {
  readonly note: string
  readonly expectedRevision?: number | undefined
}

/** Refuse a write that was meant for another revision of `note`, unless the caller's own batch made this one of it. */
export function requireRevision(
  note: StoredNote,
  expected: number | undefined,
  { ownWrites = new OwnWrites() }: Caller,
): void {
  if (expected !== undefined && !ownWrites.isAsRead(note.path, expected, note.version)) {
    throw new ToolError(
      `${note.path} is at revision ${note.version}, not ${expected}: it changed since you read it. Nothing was written: read it again.`,
      'REVISION_CONFLICT',
      { path: note.path, revision: note.version },
    )
  }
}

/**
 * Read the note, apply `edit`, and write it back guarded by the version that
 * was read. When another writer got there first, reread and reapply, so the
 * edit always lands on the current text and never replaces someone else's.
 * The run record and the call's receipt go in with it, in one transaction.
 */
export async function rewrite<Result extends object>(
  store: NoteStore,
  target: NoteTarget,
  edit: (note: StoredNote) => NoteEdit<Result> | Promise<NoteEdit<Result>>,
  caller: Caller,
): Promise<Result> {
  let note = await resolveNoteToWrite(store, target.note)
  for (let attempt = 1; attempt <= WRITE_ATTEMPTS; attempt += 1) {
    requireRevision(note, target.expectedRevision, caller)
    const { path, title, version } = note
    const { source, change, result, basedOn } = await edit(note)
    const write = { path, source, baseVersion: version, basedOn }
    const isDone =
      source === note.source
        ? await commitUnchanged(store, write, caller, result)
        : await commitNote(store, write, caller, { ...change, path, title }, result)
    if (isDone) {
      return result
    }
    const current = await store.get(path)
    if (current === null) {
      throw new ToolError(`${path} was deleted while you were writing to it.`, 'NOT_FOUND')
    }
    note = current
  }
  throw new ToolError(
    `${note.path} kept changing while you wrote to it. Nothing was written: read it and try again.`,
    'CONTENDED',
  )
}

/** What a write is, before it goes in. */
interface PlannedNote {
  readonly path: string
  readonly source: string
  readonly baseVersion: number
  readonly basedOn?: readonly WritePrecondition[] | undefined
  /** The title of a new note that must be the only one so called. */
  readonly newTitle?: string
}

/** Leave a receipt for a write that asked for what the note already says, and nothing else. */
async function commitUnchanged(
  store: NoteStore,
  { path, baseVersion, basedOn = [] }: PlannedNote,
  caller: Caller,
  result: object,
): Promise<boolean> {
  return await commitCall(
    store,
    caller,
    { preconditions: [{ path, version: baseVersion }, ...basedOn], writes: [], logs: [] },
    { path, previousRevision: baseVersion, result },
  )
}

/**
 * Write one note with its run record and the call's receipt, whose answer is
 * `result`. False, with nothing written, when the note, or one the write is
 * `basedOn`, is no longer at the version it was read at, or a note has the
 * `newTitle`.
 */
export async function commitNote(
  store: NoteStore,
  write: PlannedNote,
  caller: Caller,
  record: NoteWrite,
  result: object,
): Promise<boolean> {
  const { path, source, baseVersion, basedOn = [], newTitle } = write
  guardSource(source)
  const entry = await noteWriteEntry(store, record, caller)
  const commit = {
    preconditions: [{ path, version: baseVersion }, ...basedOn],
    newTitle,
    writes: [{ path, source, baseVersion, author: caller.agent, why: caller.why }],
    logs: entry === null ? [] : [entry],
  }
  const receipt = { path, previousRevision: baseVersion, result }
  return await commitCall(store, caller, commit, receipt)
}

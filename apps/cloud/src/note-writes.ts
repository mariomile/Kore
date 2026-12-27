import { collisionStem, noteFileStemForTitle, notePath } from '@kore/core/graph/paths'
import { TaskToolError as ToolError } from '@kore/core/tasks/task-vault'
import type { Caller } from './caller'
import { noteWriteEntry, type NoteWrite } from './cyber-brain-runs'
import { MAX_SOURCE_BYTES, byteLength, isNotePath, isPrivateSource } from './note'
import type { NoteStore, StoredNote, WriteRequest } from './store'

/** How an agent's tool call finds a note and writes to it, shared by every tool. */

/** Raised for anything the agent should read as a refusal, not a crash. */
export { ToolError }

/** How many times a structural write rereads and reapplies after losing a race. */
const WRITE_ATTEMPTS = 3

/** Collision-suffix attempts before `create_note` gives up on a title. */
const CREATE_ATTEMPTS = 20

/** A date, a path (with or without `.md`), or a title → the live note. */
export async function resolveNote(store: NoteStore, reference: string): Promise<StoredNote> {
  const ref = reference.trim()
  if (/^\d{4}-\d{2}-\d{2}$/.test(ref)) {
    const daily = await store.byDaily(ref)
    if (daily !== null) {
      return daily
    }
  }
  for (const path of ref.endsWith('.md') ? [ref] : [`${ref}.md`]) {
    if (isNotePath(path)) {
      // An agent may hold the path of a copy that `retireCopies` took away.
      const note = (await store.get(path)) ?? (await store.get(path.normalize('NFC')))
      if (note !== null) {
        return note
      }
    }
  }
  const titled = await store.byTitle(ref)
  if (titled !== null) {
    return titled
  }
  throw new ToolError(`No note matches "${ref}". Search for it first.`)
}

/** Refuse text Kore Cloud must not hold: a private note, or one past its size limit. */
export function guardSource(source: string): void {
  if (isPrivateSource(source)) {
    throw new ToolError(
      'Kore Cloud never holds private notes. Mark a note private in the Kore app instead.',
    )
  }
  if (byteLength(source) > MAX_SOURCE_BYTES) {
    throw new ToolError('The note would be larger than Kore Cloud stores (1 MB).')
  }
}

/** What a write did to the note, for its run record: everything but where the note is. */
export type NoteChange = NoteWrite extends infer Write
  ? Write extends NoteWrite
    ? Omit<Write, 'path' | 'title'>
    : never
  : never

/** One attempt of {@link rewrite}: the note's next text, and what changed for the run record. */
export interface NoteEdit {
  readonly source: string
  readonly change: NoteChange
}

/**
 * Read the note, apply `edit`, and write it back guarded by the version that
 * was read. When another writer got there first, reread and reapply, so the
 * edit always lands on the current text and never replaces someone else's.
 * The run record goes in with it, in the same transaction.
 */
export async function rewrite(
  store: NoteStore,
  reference: string,
  edit: (source: string) => NoteEdit,
  caller: Caller,
): Promise<StoredNote> {
  let note = await resolveNote(store, reference)
  for (let attempt = 1; attempt <= WRITE_ATTEMPTS; attempt += 1) {
    const { path, title, version } = note
    const { source, change } = edit(note.source)
    guardSource(source)
    const written = await commitNote(store, { path, source, baseVersion: version }, caller, {
      ...change,
      path,
      title,
    })
    if (written !== null) {
      return { ...note, source, version: written }
    }
    const current = await store.get(note.path)
    if (current === null) {
      throw new ToolError(`${note.path} was deleted while you were writing to it.`)
    }
    note = current
  }
  throw new ToolError(`${note.path} kept changing while you wrote to it. Read it and try again.`)
}

/**
 * Write one note with its run record; null, with nothing written, when the
 * note is no longer at the version the write is based on. Answers its version.
 */
export async function commitNote(
  store: NoteStore,
  write: Pick<WriteRequest, 'path' | 'source' | 'baseVersion'>,
  caller: Caller,
  record: NoteWrite,
): Promise<number | null> {
  const entry = await noteWriteEntry(store, record, caller)
  const result = await store.commit({
    preconditions: [{ path: write.path, version: write.baseVersion }],
    writes: [{ ...write, author: caller.agent, why: caller.why }],
    logs: entry === null ? [] : [entry],
  })
  return result?.outcomes[0]?.version ?? null
}

/** {@link ToolError} as a function, for helpers that take how to refuse. */
export function refuse(message: string): never {
  throw new ToolError(message)
}

/** Write a new note with a free file name for `title`, in `folder` or the vault's new-note folder. */
export async function createNote(
  store: NoteStore,
  note: { readonly title: string; readonly source: string; readonly folder?: string },
  caller: Caller,
): Promise<string> {
  const { title, source, folder } = note
  guardSource(source)
  const stem = noteFileStemForTitle(title)
  for (let ordinal = 1; ordinal <= CREATE_ATTEMPTS; ordinal += 1) {
    const name = collisionStem(stem, ordinal)
    const path = folder === undefined ? notePath(name) : `${folder}/${name}.md`
    const record = { kind: 'create', path, title } as const
    if ((await commitNote(store, { path, source, baseVersion: 0 }, caller, record)) !== null) {
      return path
    }
  }
  throw new ToolError(`No free file name for "${title}".`)
}

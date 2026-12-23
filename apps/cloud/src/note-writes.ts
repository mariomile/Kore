import { collisionStem, noteFileStemForTitle, notePath } from '@kore/core/graph/paths'
import { TaskToolError as ToolError } from '@kore/core/tasks/task-vault'
import type { Caller } from './caller'
import { logNoteWrite, type NoteWrite } from './cyber-brain-runs'
import { MAX_SOURCE_BYTES, byteLength, isNotePath, isPrivateSource } from './note'
import type { NoteStore, StoredNote } from './store'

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

/**
 * Read the note, apply `edit`, and write it back guarded by the version that
 * was read. When another writer got there first, reread and reapply, so the
 * edit always lands on the current text and never replaces someone else's.
 */
export async function rewrite(
  store: NoteStore,
  reference: string,
  edit: (source: string) => string,
  caller: Caller,
): Promise<StoredNote & { written: number }> {
  let note = await resolveNote(store, reference)
  for (let attempt = 1; attempt <= WRITE_ATTEMPTS; attempt += 1) {
    const next = edit(note.source)
    guardSource(next)
    const outcome = await store.write({
      path: note.path,
      source: next,
      baseVersion: note.version,
      author: caller.agent,
      why: caller.why,
    })
    if (outcome.status === 'ok') {
      return { ...note, source: next, version: outcome.version, written: outcome.version }
    }
    const current = await store.get(note.path)
    if (current === null) {
      throw new ToolError(`${note.path} was deleted while you were writing to it.`)
    }
    note = current
  }
  throw new ToolError(`${note.path} kept changing while you wrote to it. Read it and try again.`)
}

/** The run record every note write leaves in a cyber-brain vault. */
export async function logWrite(store: NoteStore, write: NoteWrite, caller: Caller): Promise<void> {
  await logNoteWrite(store, write, caller, guardSource, refuse)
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
    const outcome = await store.write({
      path,
      source,
      baseVersion: 0,
      author: caller.agent,
      why: caller.why,
    })
    if (outcome.status === 'ok') {
      await logWrite(store, { kind: 'create', path, title }, caller)
      return path
    }
  }
  throw new ToolError(`No free file name for "${title}".`)
}

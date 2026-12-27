import { isNotePath as isGraphNotePath } from '@kore/core/graph/paths'
import type { Caller } from './caller'
import { noteWriteEntry } from './cyber-brain-runs'
import { followLinks, planLinkMove } from './follow-links'
import { MAX_SOURCE_BYTES, byteLength } from './note'
import { sameFile } from './spelling'
import { requireRevision } from './note-writes'
import { commitCall } from './operations'
import type { NoteStore, WriteRequest } from './store'
import { ToolError } from './tool-error'

/**
 * Most linking notes one move rewrites, in the same atomic batch as the move.
 * Each costs two parses of the note (respell its links, then index it), about
 * 0.3 ms per KB: measured locally on a real vault, 0.7 ms fixed and 4.1 ms
 * per linker at p95. Five is the bound a push already gives unparsed writes
 * (`MAX_UNPARSED_PUSH_WRITES`). The rest go to `failed` for edit_note.
 */
export const MAX_LINK_REWRITES = 5

/**
 * Candidates read per move, from the full-text indexes (`NoteStore.mentioning`):
 * bounds what a move reads and returns however many notes link to the path;
 * the ones past the rewrite cap are named in `failed` so the agent can fix them.
 */
const MAX_CANDIDATES = 100

/** The cap in words, for the agent. */
export const linkingNotes = `${MAX_LINK_REWRITES} linking notes`

/** A linking note the move left pointing at the old path, and why. */
export interface MoveFailure {
  path: string
  reason: string
}

export interface MoveResult {
  from: string
  to: string
  /** Notes whose links to the note now reach it by its new path or name, written with the move. */
  rewritten: string[]
  /** Notes that may still link to the old path or name. The move itself happened. */
  failed: MoveFailure[]
}

export interface MoveOptions {
  /** The note's text at `to`, when the move rewrites it in the same batch (a throw moves nothing); its text at `from` otherwise. */
  readonly rewrite?: (source: string) => string
  /** An agent's own move, which leaves a run record; a connector's settings job leaves none. */
  readonly logsRun?: boolean
  /** The revision of the note at `from` the caller read, if it said. */
  readonly expectedRevision?: number | undefined
}

/**
 * Move a live note from `from` to `to` and retarget the links other notes
 * hold to it, by path and (when the file's name changes) by name, in one D1
 * batch. A name another note has too is left alone. The batch writes only
 * while `from` is still at the version read and `to` is still free, so a
 * concurrent edit or create fails the whole move cleanly. The old path's tombstone names `to`,
 * so Kore Cloud and every device treat it as a move, not a deletion (no
 * Recently deleted entry, no mass-deletion count). A linking note edited
 * between the read and the batch keeps its old link and is reported in
 * `failed`; the move does not wait on it. A run log keeps the links it quotes:
 * it says what was written then.
 */
export async function moveNote(
  store: NoteStore,
  from: string,
  destination: string,
  caller: Caller,
  { rewrite, logsRun = false, expectedRevision }: MoveOptions = {},
): Promise<MoveResult> {
  // One spelling for every new path (`spelling.ts`); `from` is taken as it is stored.
  const to = destination.normalize('NFC')
  const by = { author: caller.agent, why: caller.why ?? null }
  for (const [key, path] of [
    ['from', from],
    ['to', to],
  ] as const) {
    if (!isGraphNotePath(path)) {
      throw new ToolError(
        `\`${key}\` must be a vault-relative Markdown path such as "projects/acme/plan.md": no "..", leading "/", backslash, drive letter, or hidden (dot) segment. Got "${path}".`,
      )
    }
  }
  if (from === to) {
    throw new ToolError('`from` and `to` are the same path.')
  }
  if (sameFile(from, to)) {
    throw new ToolError('`from` and `to` differ only in capitals, which is one file on a Mac.')
  }
  const note = await store.get(from)
  if (note === null) {
    throw new ToolError(
      `No note at "${from}". Pass the exact path from search or read_note.`,
      'NOT_FOUND',
    )
  }
  requireRevision(note, expectedRevision)
  if ((await store.get(to)) !== null) {
    throw new ToolError(`A note already exists at "${to}". Pick another path.`, 'ALREADY_EXISTS')
  }

  const move = await planLinkMove(store, note, to)
  if (move === null) {
    throw new ToolError(`"${to}" has no wiki-link spelling (it holds [, ], |, # or a line break).`)
  }
  const { name } = move
  // At the vault's top only `[[/Plan]]` is a path: `[[Plan]]` is the name.
  const oldPath = from.includes('/') ? move.path.from : `/${move.path.from}`
  const [byPath, byName] = await Promise.all([
    store.mentioning(oldPath, MAX_CANDIDATES),
    name === null ? [] : store.mentioning(name.from, MAX_CANDIDATES),
  ])
  const linkers = new Map([...byPath, ...byName].map((linker) => [linker.path, linker]))
  linkers.delete(from)
  const others = [...linkers.values()]

  const failed: MoveFailure[] = []
  const own = followLinks(rewrite?.(note.source) ?? note.source, move)
  if (own.left !== null) {
    failed.push({ path: to, reason: own.left })
  }
  let rewrites: WriteRequest[] = []
  for (const linker of others.slice(0, MAX_LINK_REWRITES)) {
    const { source, left } = followLinks(linker.source, move)
    if (left !== null) {
      failed.push({ path: linker.path, reason: left })
    }
    if (source === linker.source) {
      continue
    }
    if (byteLength(source) > MAX_SOURCE_BYTES) {
      failed.push({ path: linker.path, reason: 'too large after the rewrite; its links stay old' })
      continue
    }
    rewrites.push({ path: linker.path, source, baseVersion: linker.version, ...by })
  }
  const spellings = [oldPath, ...(name === null ? [] : [name.from])].map((link) => `[[${link}]]`)
  for (const other of others.slice(MAX_LINK_REWRITES)) {
    failed.push({
      path: other.path,
      reason: `not checked: a move rewrites the links of at most ${linkingNotes}. Fix any ${spellings.join(' or ')} link here with edit_note`,
    })
  }

  // Each round that loses a race drops the linking notes that changed, so the
  // record in the same commit names exactly the notes it rewrote.
  for (;;) {
    const rewritten = rewrites.map(({ path }) => path)
    const run = logsRun
      ? await noteWriteEntry(
          store,
          { kind: 'move', path: to, from, title: note.title, linkers: rewritten },
          caller,
        )
      : null
    const writes: WriteRequest[] = [
      { path: from, source: null, baseVersion: note.version, ...by, movedTo: to },
      { path: to, source: own.source, baseVersion: 0, ...by },
      ...rewrites,
    ]
    const moved: MoveResult = { from, to, rewritten, failed }
    const commit = {
      preconditions: writes.map(({ path, baseVersion }) => ({ path, version: baseVersion })),
      writes,
      logs: run === null ? [] : [run],
    }
    const receipt = { path: to, previousRevision: note.version, result: moved }
    if ((await commitCall(store, caller, commit, receipt)) !== null) {
      return moved
    }
    const versions = await store.versions(rewritten)
    const unchanged = rewrites.filter(({ path, baseVersion }) => versions.get(path) === baseVersion)
    const changed = rewrites.filter((request) => !unchanged.includes(request))
    if (changed.length === 0) {
      throw new ToolError(
        `"${from}" changed, or a note appeared at "${to}", while moving it. Nothing was moved; read it again and retry.`,
        'TEMPORARY',
      )
    }
    for (const { path } of changed) {
      failed.push({
        path,
        reason: 'changed while moving, so its links stay old. Read it and fix them',
      })
    }
    rewrites = unchanged
  }
}

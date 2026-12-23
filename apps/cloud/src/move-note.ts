import { isNotePath as isGraphNotePath } from '@kore/core/graph/paths'
import { rewritePathLinksForMove } from '@kore/core/indexing/rename'
import type { Caller } from './caller'
import type { Refuse } from './cyber-brain-tools'
import { MAX_SOURCE_BYTES, byteLength } from './note'
import { sameFile } from './spelling'
import type { NoteStore, StoredNote, WriteRequest } from './store'

/**
 * Most linking notes one move rewrites, in the same atomic batch as the move.
 * Each costs two parses of the note (find its links, then index it), about
 * 0.3 ms per KB: measured locally on a real vault, 0.7 ms fixed and 4.1 ms
 * per linker at p95. Five is the bound a push already gives unparsed writes
 * (`MAX_UNPARSED_PUSH_WRITES`), and less than the ~32 ms the cyber-brain run
 * log costs every write tool in a memory vault, so the cap is not what decides
 * whether a request fits the CPU budget. The rest go to `failed` for edit_note.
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
  /** Notes whose `[[old/path]]` links now name the new path, written with the move. */
  rewritten: string[]
  /** Notes that may still link to the old path. The move itself happened. */
  failed: MoveFailure[]
}

/** What the run log needs beside the result. */
export interface MovedNote extends MoveResult {
  title: string
}

/**
 * Move a live note from `from` to `to` and retarget the path links other
 * notes hold to it, in one D1 batch. The batch writes only while `from` is
 * still at the version read and `to` is still free, so a concurrent edit or
 * create fails the whole move cleanly. The old path's tombstone names `to`,
 * so Kore Cloud and every device treat it as a move, not a deletion (no
 * Recently deleted entry, no mass-deletion count). A linking note edited
 * between the read and the batch keeps its old link and is reported in
 * `failed`; the move does not wait on it.
 */
export async function moveNote(
  store: NoteStore,
  from: string,
  destination: string,
  caller: Caller,
  refuse: Refuse,
  /** The note's text at `to`, when the move rewrites it in the same batch (a throw moves nothing); its text at `from` otherwise. */
  rewrite?: (source: string) => string,
): Promise<MovedNote> {
  // One spelling for every new path (`spelling.ts`); `from` is taken as it is stored.
  const to = destination.normalize('NFC')
  const by = { author: caller.agent, why: caller.why ?? null }
  for (const [key, path] of [
    ['from', from],
    ['to', to],
  ] as const) {
    if (!isGraphNotePath(path)) {
      refuse(
        `\`${key}\` must be a vault-relative Markdown path such as "projects/acme/plan.md": no "..", leading "/", backslash, drive letter, or hidden (dot) segment. Got "${path}".`,
      )
    }
  }
  if (from === to) {
    refuse('`from` and `to` are the same path.')
  }
  if (sameFile(from, to)) {
    refuse('`from` and `to` differ only in capitals, which is one file on Mac and iPhone.')
  }
  const note = await store.get(from)
  if (note === null) {
    refuse(`No note at "${from}". Pass the exact path from search or read_note.`)
  }
  if ((await store.get(to)) !== null) {
    refuse(`A note already exists at "${to}". Pick another path.`)
  }

  const others = (await store.mentioning(from, MAX_CANDIDATES)).filter(
    (candidate) => candidate.path !== from,
  )
  const checked = new Map(others.slice(0, MAX_LINK_REWRITES).map((other) => [other.path, other]))
  const next = new Map<string, string>()
  let planned: { rewritten: string[]; failed: string[] }
  try {
    planned = await rewritePathLinksForMove(from, to, {
      pathLinkSources: async () => [...checked.keys()],
      read: async (path) => (checked.get(path) as StoredNote).source,
      write: async (path, content) => {
        next.set(path, content)
      },
    })
  } catch {
    refuse(
      `"${to}" has no wiki-link spelling ([, ], |, # or a line break), so links could not name it.`,
    )
  }

  const failed: MoveFailure[] = planned.failed.map((path) => ({
    path,
    reason: 'its links could not be rewritten; it still links to the old path',
  }))
  const rewrites: WriteRequest[] = []
  for (const path of planned.rewritten) {
    const source = next.get(path) as string
    if (byteLength(source) > MAX_SOURCE_BYTES) {
      failed.push({ path, reason: 'too large after the rewrite; it still links to the old path' })
      continue
    }
    const linker = checked.get(path) as StoredNote
    rewrites.push({ path, source, baseVersion: linker.version, ...by })
  }
  // A vault-root destination is linked by name, which the move leaves alone.
  const unchecked = to.includes('/') ? others.slice(MAX_LINK_REWRITES) : []
  for (const other of unchecked) {
    failed.push({
      path: other.path,
      reason: `not checked: a move rewrites the links of at most ${linkingNotes}. Fix any [[${from.replace(/\.md$/, '')}]] link here with edit_note`,
    })
  }

  const outcomes = await store.writeManyIf(
    [
      { path: from, version: note.version },
      { path: to, version: 0 },
    ],
    [
      { path: from, source: null, baseVersion: note.version, ...by, movedTo: to },
      { path: to, source: rewrite?.(note.source) ?? note.source, baseVersion: 0, ...by },
      ...rewrites,
    ],
  )
  if (outcomes === null) {
    refuse(
      `"${from}" changed, or a note appeared at "${to}", while moving it. Nothing was moved; read it again and retry.`,
    )
  }
  const rewritten: string[] = []
  for (const [index, request] of rewrites.entries()) {
    if (outcomes[index + 2]?.status === 'ok') {
      rewritten.push(request.path)
    } else {
      failed.push({
        path: request.path,
        reason: 'changed while moving; it still links to the old path. Read it and fix the link',
      })
    }
  }
  return { from, to, rewritten, failed, title: note.title }
}

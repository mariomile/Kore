import { foldGraphPath, mayContainNotes } from '@kore/core/graph/paths'
import { rewritePathLinksForMove } from '@kore/core/indexing/rename'
import type { Refuse } from './cyber-brain-tools'
import { MAX_SOURCE_BYTES, byteLength, isNotePath } from './note'
import type { NoteStore, StoredNote, WriteRequest } from './store'

/**
 * Most linking notes one move rewrites. Each costs two parses of the note
 * (find its links, then index it), about 1 ms of CPU each, and Workers Free
 * allows 10 ms per request; it also keeps the batch well under D1's
 * per-invocation query cap (the same bound as `MAX_UNPARSED_PUSH_WRITES`).
 */
export const MAX_LINK_REWRITES = 5

/** Further notes that may link to the old path, named in `failed` so the agent can fix them. */
const MAX_UNCHECKED = 20

/**
 * Search hits read per move. Unranked FTS stops at the limit, so this bounds
 * the rows a move reads however many notes mention the path.
 */
const MAX_CANDIDATES = 50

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
 * create fails the whole move cleanly. A linking note edited between the read
 * and the batch keeps its old link and is reported in `failed`; the move does
 * not wait on it.
 */
export async function moveNote(
  store: NoteStore,
  from: string,
  to: string,
  author: string | null,
  refuse: Refuse,
): Promise<MovedNote> {
  for (const [key, path] of [
    ['from', from],
    ['to', to],
  ] as const) {
    if (!isNotePath(path) || !mayContainNotes(path)) {
      refuse(
        `\`${key}\` must be a vault-relative Markdown path such as "projects/acme/plan.md": no "..", leading "/", backslash, hidden (dot) segment, or reserved folder (assets, audio-memos). Got "${path}".`,
      )
    }
  }
  if (from === to) {
    refuse('`from` and `to` are the same path.')
  }
  const note = await store.get(from)
  if (note === null) {
    refuse(`No note at "${from}". Pass the exact path from search or read_note.`)
  }
  if ((await store.get(to)) !== null) {
    refuse(`A note already exists at "${to}". Pick another path.`)
  }

  // The FTS phrase is a superset; a note whose folded source never spells
  // the old path cannot link to it by path, so only the rest spend a parse.
  const stem = foldGraphPath(from.replace(/\.md$/, ''))
  const others = (await store.mentioning(from, MAX_CANDIDATES)).filter(
    (candidate) => candidate.path !== from && foldGraphPath(candidate.source).includes(stem),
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
    rewrites.push({ path, source, baseVersion: linker.version, author })
  }
  // A vault-root destination is linked by name, which the move leaves alone.
  const unchecked = to.includes('/')
    ? others.slice(MAX_LINK_REWRITES, MAX_LINK_REWRITES + MAX_UNCHECKED)
    : []
  for (const other of unchecked) {
    failed.push({
      path: other.path,
      reason: `not checked: a move rewrites the links of at most ${MAX_LINK_REWRITES} notes. Fix any [[${from.replace(/\.md$/, '')}]] link here with edit_note`,
    })
  }

  const outcomes = await store.writeManyIf(
    [
      { path: from, version: note.version },
      { path: to, version: 0 },
    ],
    [
      { path: from, source: null, baseVersion: note.version, author },
      { path: to, source: note.source, baseVersion: 0, author },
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

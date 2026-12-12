/**
 * App-global fan-out for file and folder moves (`docs/readable-filenames.md`).
 * The rename pipeline and the id-healing path emit here after a note's move
 * lands, and a folder move emits once for the folder after its notes; the
 * router rewrites its history entries so the current route (and back/forward)
 * follow the file, open tabs and recent opens follow it too, and the owning
 * pane adopts its retargeted session instead of reloading. Module-level —
 * like the open-documents service — because a move can settle from teardown
 * or quit paths where no pane is mounted.
 *
 * `from` may be a note or a folder: subscribers read every path through
 * {@link movedPath}, so a base, a canvas or a PDF open inside a moved folder
 * follows it exactly as a note does.
 */

export type NoteMovedListener = (from: string, to: string) => void

/**
 * Where `path` lives after `from` (a file or a folder) moved to `to`, or null
 * when the move does not touch it.
 */
export function movedPath(path: string, from: string, to: string): string | null {
  if (path === from) {
    return to
  }
  return path.startsWith(`${from}/`) ? `${to}${path.slice(from.length)}` : null
}

/** The kinds of route and tab that show one vault file. */
const FILE_KINDS: ReadonlySet<string> = new Set(['note', 'base', 'canvas', 'localGraph', 'file'])

/**
 * `item` (a route or an open tab) pointed at its file's new place, or null
 * when it shows no file the move touched. Library items are left alone: their
 * path is relative to a library root, not the vault.
 */
export function withMovedPath<Item extends { kind: string; path?: string | null }>(
  item: Item,
  from: string,
  to: string,
): Item | null {
  if (!FILE_KINDS.has(item.kind) || typeof item.path !== 'string') {
    return null
  }
  const path = movedPath(item.path, from, to)
  return path === null ? null : { ...item, path }
}

const listeners = new Set<NoteMovedListener>()

/** Subscribe to note moves; returns the unsubscribe. */
export function onNoteMoved(listener: NoteMovedListener): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

/**
 * Announce a landed move to every subscriber. Listeners are isolated: the
 * emit runs inside the rename pipeline's success path, and a throwing
 * subscriber must not get reported as a failed move (the move already
 * landed).
 */
export function emitNoteMoved(from: string, to: string): void {
  for (const listener of listeners) {
    try {
      listener(from, to)
    } catch (cause) {
      console.error('note-moved listener failed:', cause)
    }
  }
}

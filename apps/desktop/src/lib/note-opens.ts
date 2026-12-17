import { useEffect, useSyncExternalStore } from 'react'
import { z } from 'zod'
import type { AllNotesSort, OpenedAtByPath } from '@kore/core'
import { movedPath, onNoteMoved } from '@/lib/note-moves'
import type { Route } from '@/routing/route'
import { useGraph } from '@/providers/graph-provider'

/**
 * When this device last opened each note or file, per vault: what the
 * Notes list's "Last opened" sort reads. A per-device view memory like the
 * heading folds, so it lives in local storage, follows renames, and starts
 * empty wherever storage is unavailable.
 */

const STORAGE_KEY = 'kore.noteOpens'
/** Documents remembered per vault; the least recently opened go first. */
const LIMIT = 1000

/** Stored per vault as `[path, openedMs]` pairs, oldest first. */
const storedSchema = z.record(z.string(), z.array(z.tuple([z.string(), z.number()]))).catch({})

const NONE: OpenedAtByPath = new Map()

let opens: Map<string, Map<string, number>> | null = null
const listeners = new Set<() => void>()

function load(): Map<string, Map<string, number>> {
  if (opens !== null) {
    return opens
  }
  try {
    const stored = storedSchema.parse(JSON.parse(localStorage.getItem(STORAGE_KEY) ?? '{}'))
    opens = new Map(Object.entries(stored).map(([vault, pairs]) => [vault, new Map(pairs)]))
  } catch {
    opens = new Map()
  }
  return opens
}

/** Swap in the vault's next map (a new identity, so snapshots change) and persist. */
function commit(vault: string, next: Map<string, number>): void {
  const all = load()
  for (const oldest of [...next.keys()].slice(0, Math.max(0, next.size - LIMIT))) {
    next.delete(oldest)
  }
  all.set(vault, next)
  try {
    localStorage.setItem(
      STORAGE_KEY,
      JSON.stringify(Object.fromEntries([...all].map(([key, map]) => [key, [...map]]))),
    )
  } catch {
    // Storage is unavailable; the opens last for this launch.
  }
  for (const listener of listeners) {
    listener()
  }
}

/** When `vault`'s documents were last opened on this device. */
export function noteOpens(vault: string): OpenedAtByPath {
  return load().get(vault) ?? NONE
}

/** Remember that `path` of `vault` was just opened. */
export function recordNoteOpen(vault: string, path: string, now: number = Date.now()): void {
  const current = load().get(vault)
  if (current !== undefined && [...current.keys()].at(-1) === path) {
    // Already the latest open: the order would not change, so skip the write.
    return
  }
  const next = new Map(current)
  next.delete(path)
  next.set(path, now)
  commit(vault, next)
}

/** Carry open times over after `from` (a file or a folder) moved to `to`. */
export function moveNoteOpen(vault: string, from: string, to: string): void {
  const current = load().get(vault)
  if (
    current === undefined ||
    ![...current.keys()].some((path) => movedPath(path, from, to) !== null)
  ) {
    return
  }
  // Rebuilt in order so a moved entry keeps its place among the opens.
  commit(
    vault,
    new Map(
      [...current].map(([path, at]): [string, number] => [movedPath(path, from, to) ?? path, at]),
    ),
  )
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

/**
 * The open vault's open times, live, for a list sorted by `sort`. Empty for
 * every other sort, so recording an open never re-sorts a list that ignores
 * it.
 */
export function useNoteOpensFor(sort: AllNotesSort): OpenedAtByPath {
  const { graph } = useGraph()
  const vault = sort === 'opened-desc' ? (graph?.root ?? null) : null
  return useSyncExternalStore(subscribe, () => (vault === null ? NONE : noteOpens(vault)))
}

/** The document a route shows, if it is one the Notes list can sort: a note or a file. */
export function openedDocumentPath(route: Route): string | null {
  // A ⌘N note is recorded under its placeholder name too: the birth rename
  // carries the time over (see `useRecordNoteOpens`), and one never saved
  // simply never appears in a list.
  return route.kind === 'note' || route.kind === 'file' ? route.path : null
}

/**
 * Records every note or file the route lands on, and keeps the vault's open
 * times on renamed files. Mount once per window's active route: the Mac's
 * focused pane, the iPhone's stack.
 */
export function useRecordNoteOpens(vault: string | null, route: Route): void {
  const path = openedDocumentPath(route)
  useEffect(() => {
    if (vault !== null && path !== null) {
      recordNoteOpen(vault, path)
    }
  }, [vault, path])

  useEffect(() => {
    if (vault === null) {
      return
    }
    return onNoteMoved((from, to) => moveNoteOpen(vault, from, to))
  }, [vault])
}

/** Test seam: forget the cached opens so the next read reloads storage. */
export function resetNoteOpensForTests(): void {
  opens = null
}

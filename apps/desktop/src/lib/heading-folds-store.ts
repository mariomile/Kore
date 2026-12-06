import { z } from 'zod'

/**
 * Which headings are folded in which note, remembered across launches so a
 * long note reopens the way you left it. Per vault and note path; a note
 * with nothing folded keeps no entry. Best-effort like every view memory:
 * without storage, folds last for the launch.
 */

const STORAGE_KEY = 'kore.headingFolds'
/** Notes remembered at most; the least recently folded go first. */
const LIMIT = 500

const storedSchema = z.array(z.tuple([z.string(), z.array(z.string())])).catch([])

let folds: Map<string, readonly string[]> | null = null

function load(): Map<string, readonly string[]> {
  if (folds !== null) {
    return folds
  }
  try {
    folds = new Map(storedSchema.parse(JSON.parse(localStorage.getItem(STORAGE_KEY) ?? '[]')))
  } catch {
    folds = new Map()
  }
  return folds
}

function entryKey(vault: string, path: string): string {
  return `${vault}\n${path}`
}

/** The heading keys folded in `path` of `vault`. */
export function readHeadingFolds(vault: string, path: string): ReadonlySet<string> {
  return new Set(load().get(entryKey(vault, path)) ?? [])
}

/** Remember the heading keys folded in `path` of `vault`. */
export function writeHeadingFolds(vault: string, path: string, folded: ReadonlySet<string>): void {
  const all = load()
  const key = entryKey(vault, path)
  all.delete(key)
  if (folded.size > 0) {
    all.set(key, [...folded])
  }
  for (const oldest of [...all.keys()].slice(0, Math.max(0, all.size - LIMIT))) {
    all.delete(oldest)
  }
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify([...all]))
  } catch {
    // Storage is unavailable; the folds stay for this launch.
  }
}

import { useSyncExternalStore } from 'react'
import type { CloudNoteVersion } from '@kore/core'

/**
 * The earlier version of a note being looked at: picked in the Versions list,
 * shown in the note's own pane (what it changed, against the version before
 * it) until "Back to current" or a restore. One per window, like the peek.
 */
export interface VersionPreview {
  path: string
  version: CloudNoteVersion
  /** The text before it, to show what it changed; null for a note's first text. */
  previous: string | null
}

let preview: VersionPreview | null = null
const listeners = new Set<() => void>()

export function setVersionPreview(next: VersionPreview | null): void {
  if (next === preview) {
    return
  }
  preview = next
  for (const listener of listeners) {
    listener()
  }
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

function read(): VersionPreview | null {
  return preview
}

/** The version being looked at, or null; with `path`, only one of that note. */
export function useVersionPreview(path?: string): VersionPreview | null {
  const current = useSyncExternalStore(subscribe, read, read)
  return current === null || (path !== undefined && current.path !== path) ? null : current
}

/** The look at `versions[index]`, or null for the current text (index 0). */
export function previewAt(
  path: string,
  versions: readonly CloudNoteVersion[],
  index: number,
): VersionPreview | null {
  const version = versions[index]
  if (index === 0 || version === undefined) {
    return null
  }
  return { path, version, previous: versions[index + 1]?.source ?? null }
}

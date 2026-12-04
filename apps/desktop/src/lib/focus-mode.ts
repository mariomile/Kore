import { useSyncExternalStore } from 'react'

/**
 * Focus mode: the chrome steps away (rails, tab bar, iPhone header and tab
 * bar) and the note dims everything but the block being written. One
 * session-only flag, mirrored on `<html data-focus-mode>` so the hiding is
 * plain CSS and toggling re-renders nothing but the focus bar. The word
 * count is the focused editor's, reported off the keystroke path.
 */

interface FocusModeSnapshot {
  readonly active: boolean
  /** Words in the note being written, or null before an editor reports. */
  readonly words: number | null
}

let snapshot: FocusModeSnapshot = { active: false, words: null }
const listeners = new Set<() => void>()

function publish(next: FocusModeSnapshot): void {
  snapshot = next
  for (const listener of listeners) listener()
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

/** Turn focus mode on or off. */
export function setFocusMode(active: boolean): void {
  if (snapshot.active === active) return
  if (active) {
    document.documentElement.dataset['focusMode'] = ''
  } else {
    delete document.documentElement.dataset['focusMode']
  }
  publish({ active, words: active ? snapshot.words : null })
}

export function toggleFocusMode(): void {
  setFocusMode(!snapshot.active)
}

/** The focused editor's word count, while focus mode is on. */
export function reportFocusWords(words: number): void {
  if (!snapshot.active || snapshot.words === words) return
  publish({ ...snapshot, words })
}

export function useFocusMode(): FocusModeSnapshot {
  return useSyncExternalStore(
    subscribe,
    () => snapshot,
    () => snapshot,
  )
}

/** Words in `text`: runs of non-space characters, the count writers expect. */
export function countWords(text: string): number {
  return text.match(/\S+/g)?.length ?? 0
}

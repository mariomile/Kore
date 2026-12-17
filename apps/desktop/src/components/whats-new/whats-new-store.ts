import { useSyncExternalStore } from 'react'

/**
 * Whether "What's new" is showing, shared by everything that opens it (the
 * About row, the post-update toast) and the one dialog or drawer each surface
 * mounts at its root.
 */
export interface WhatsNewState {
  open: boolean
  /**
   * The version the person ran before this update, when the list was opened
   * from the update announcement: releases after it are shown as new.
   */
  since: string | null
}

const CLOSED: WhatsNewState = { open: false, since: null }

let state: WhatsNewState = CLOSED
const listeners = new Set<() => void>()

function setState(next: WhatsNewState): void {
  state = next
  for (const listener of listeners) {
    listener()
  }
}

export function openWhatsNew(since: string | null = null): void {
  setState({ open: true, since })
}

/** The dialog's and sheet's `onOpenChange`: they only ever close themselves. */
export function onWhatsNewOpenChange(open: boolean): void {
  if (!open) {
    // Keep `since` so the closing animation still renders the same list.
    setState({ ...state, open: false })
  }
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

export function useWhatsNew(): WhatsNewState {
  return useSyncExternalStore(subscribe, () => state)
}

import { useSyncExternalStore } from 'react'

function subscribe(listener: () => void): () => void {
  document.addEventListener('visibilitychange', listener)
  return () => document.removeEventListener('visibilitychange', listener)
}

function getVisible(): boolean {
  return document.visibilityState !== 'hidden'
}

/** Whether the app is on screen (`document.visibilityState`), live. */
export function useDocumentVisible(): boolean {
  return useSyncExternalStore(subscribe, getVisible)
}

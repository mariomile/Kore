import { useSyncExternalStore } from 'react'
import { needsModelDownloadConsent } from '@kore/core'
import { ensureEmbeddingsVisibly } from '@/lib/semantic'

/**
 * The metered-network gate on the model download (~330 MB). An iPhone on
 * cellular, a hotspot or Low Data Mode does not start it on its own: the
 * automatic load waits for an unmetered network, and the settings ask first
 * when the user turns semantic search on. Agreeing once holds for the rest of
 * the session. Other builds never report a metered network, so the gate is
 * always open there.
 */
let meteredAllowed = false
let waiting = false
const listeners = new Set<() => void>()

function setWaiting(next: boolean): void {
  if (waiting === next) {
    return
  }
  waiting = next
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

function getWaiting(): boolean {
  return waiting
}

/** Whether the automatic load is holding the download for an unmetered network. */
export function useWaitingForUnmeteredNetwork(): boolean {
  return useSyncExternalStore(subscribe, getWaiting)
}

/**
 * Whether turning semantic search on now would download over a metered
 * network the user has not agreed to. A failed probe reads as "no": the
 * download then behaves as it always did.
 */
export async function modelDownloadNeedsConsent(): Promise<boolean> {
  if (meteredAllowed) {
    return false
  }
  try {
    return await needsModelDownloadConsent()
  } catch {
    return false
  }
}

/** The user agreed to download over the metered network, for this session. */
export function allowMeteredModelDownload(): void {
  meteredAllowed = true
  setWaiting(false)
}

/**
 * The automatic load: load the model, unless that would download it over a
 * metered network; then wait (`useWaitingForUnmeteredNetwork`) until the next
 * attempt finds an unmetered one or the user agrees.
 */
export async function ensureEmbeddingsWhenUnmetered(): Promise<void> {
  if (await modelDownloadNeedsConsent()) {
    setWaiting(true)
    return
  }
  setWaiting(false)
  await ensureEmbeddingsVisibly()
}

/** Test-only: forget the session's consent and the waiting state. */
export function resetModelDownloadGateForTests(): void {
  meteredAllowed = false
  setWaiting(false)
}

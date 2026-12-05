import type { EmbedStatus } from '@kore/core'
import type { EmbeddingBackfillProgress } from '@/lib/semantic'

/** Where semantic search is, as a settings screen shows it. */
export type SemanticSearchPhase =
  | { kind: 'off' }
  | { kind: 'waiting' }
  | { kind: 'preparing' }
  | { kind: 'downloading'; fraction: number }
  | { kind: 'indexing'; done: number; total: number }
  | { kind: 'ready' }
  | { kind: 'failed'; message: string }

/**
 * One phase from the setting, the runtime status, the metered-network wait
 * and the backfill's progress. A model released after idling is `ready`: the
 * next search reloads it from disk.
 */
export function semanticSearchPhase(input: {
  enabled: boolean
  status: EmbedStatus
  waitingForUnmetered: boolean
  progress: EmbeddingBackfillProgress | null
}): SemanticSearchPhase {
  const { enabled, status, waitingForUnmetered, progress } = input
  if (!enabled) {
    return { kind: 'off' }
  }
  switch (status.status) {
    case 'loading': {
      const bytes = status.progress
      return bytes !== undefined && bytes.total > 0 && bytes.downloaded < bytes.total
        ? { kind: 'downloading', fraction: bytes.downloaded / bytes.total }
        : { kind: 'preparing' }
    }
    case 'ready':
    case 'unloaded':
      return progress !== null && progress.done < progress.total
        ? { kind: 'indexing', done: progress.done, total: progress.total }
        : { kind: 'ready' }
    case 'failed':
      return { kind: 'failed', message: status.message }
    case 'uninitialized':
      return waitingForUnmetered ? { kind: 'waiting' } : { kind: 'preparing' }
  }
}

/** The status text of a phase semantic search is on in. */
export function semanticSearchStatusLabel(phase: SemanticSearchPhase): string {
  switch (phase.kind) {
    case 'off':
      return 'Off'
    case 'waiting':
      return 'Waiting for Wi-Fi'
    case 'preparing':
      return 'Preparing'
    case 'downloading':
      return `Downloading ${Math.floor(phase.fraction * 100)}%`
    case 'indexing':
      return `Indexing ${phase.done} of ${phase.total}`
    case 'ready':
      return 'Ready'
    case 'failed':
      return 'Failed'
  }
}

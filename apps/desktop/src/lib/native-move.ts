import {
  captureSharedInboxRelay,
  drainCaptureInbox,
  handoffVaults,
  isICloudRoot,
  koreCloudCanSyncPhoneVault,
  listStaged,
  loadKoreCloudAccessForVault,
  mobileStorage,
  recordingStatus,
  withdrawNativeHandoff,
  writeNativeHandoff,
  type CloudSyncStatus,
  type GraphInfo,
  type SettledCloudSync,
} from '@kore/core'
import { appendResourceSource } from '@/lib/resource-sources'
import { startCloudSync } from '@/lib/start-cloud-sync'

/** What waits for the new app, counted by the handoff itself. */
export interface NativeMoveContents {
  /** Where the new app finds the notes that do not travel; null when they all do. */
  notesIn: 'Kore Cloud' | 'iCloud Drive' | null
  /** Files that travel, such as private notes and recordings. */
  files: number
  chats: number
}

export type NativeMovePacking =
  | { phase: 'blocked'; message: string }
  | { phase: 'ready'; contents: NativeMoveContents }

/**
 * Pack everything the new iPhone app needs into the folder both apps read.
 * Runs with nothing else of the vault mounted, so no edit can slip in after
 * the copy; `signal` stops it when the user goes back to their notes. Blocks,
 * with a reason, rather than leave something behind.
 */
export async function packForNative(
  graph: GraphInfo,
  signal: AbortSignal,
): Promise<NativeMovePacking> {
  signal.throwIfAborted()
  if ((await recordingStatus()).recording) {
    return blocked('A voice recording is still running. Go back to your notes to finish it.')
  }
  if ((await listStaged()).length > 0) {
    return blocked('A voice recording is still being saved. Go back to your notes to finish it.')
  }
  // What the share sheet collected becomes notes first, so it syncs and travels as one.
  await captureSharedInboxRelay(graph.generation)
  const left = (): boolean => signal.aborted
  const { stopped } = await drainCaptureInbox({
    generation: graph.generation,
    isStale: left,
    updateResourceSources: (path, sourceLink, generation) =>
      appendResourceSource(path, sourceLink, generation, left),
  })
  signal.throwIfAborted()
  if (stopped !== null) {
    return blocked(`Something you shared to Kore isn’t in your notes yet: ${stopped.message}`)
  }

  const synced = await catchUpWithKoreCloud(graph, signal)
  signal.throwIfAborted()
  if (synced !== null) {
    const { notes, attachments } = synced
    // An attachment Kore Cloud could not take travels itself (it is not in
    // `held`), so only a question about deletions waits for the user.
    const waiting = attachments.state === 'paused' ? attachments : notes
    if (waiting.state !== 'idle') {
      return blocked(waitingFor(waiting))
    }
  }
  const vaults = handoffVaults(
    await mobileStorage(),
    synced === null ? null : { root: graph.root, held: synced.held },
  )
  signal.throwIfAborted()
  const handoff = await writeNativeHandoff(vaults)
  // From here on the share sheet refuses, but something may have been shared
  // while this packed: it goes in a new copy.
  if ((await captureSharedInboxRelay(graph.generation)) > 0) {
    await withdrawNativeHandoff()
    return await packForNative(graph, signal)
  }
  const total = (count: (vault: (typeof handoff.vaults)[number]) => number): number =>
    handoff.vaults.reduce((sum, vault) => sum + count(vault), 0)
  return {
    phase: 'ready',
    contents: {
      notesIn: isICloudRoot(graph.root) ? 'iCloud Drive' : synced === null ? null : 'Kore Cloud',
      files: total((vault) => vault.files),
      chats: total((vault) => vault.conversations),
    },
  }
}

/** One full sync round; null when Kore Cloud does not sync this vault. */
async function catchUpWithKoreCloud(
  graph: GraphInfo,
  signal: AbortSignal,
): Promise<SettledCloudSync | null> {
  const access = await loadKoreCloudAccessForVault(graph.root)
  if (access === null || !koreCloudCanSyncPhoneVault(access.vaultRoot)) {
    return null
  }
  const sync = await startCloudSync(graph, access, () => {})
  try {
    signal.throwIfAborted()
    return await Promise.race([sync.settled(), aborted(signal)])
  } finally {
    sync.stop()
  }
}

/** Rejects when `signal` aborts, so a slow network never holds the user here. */
function aborted(signal: AbortSignal): Promise<never> {
  return new Promise((_resolve, reject) => {
    signal.addEventListener('abort', () => reject(signal.reason), { once: true })
  })
}

function blocked(message: string): NativeMovePacking {
  return { phase: 'blocked', message }
}

function waitingFor(status: Exclude<CloudSyncStatus, { state: 'idle' }>): string {
  switch (status.state) {
    case 'offline':
      return `Your latest notes aren’t in Kore Cloud yet: ${status.message}`
    case 'paused':
      return 'Kore Cloud is waiting for your yes to delete some notes. Go back to your notes and open Settings, Sync.'
    case 'syncing':
      return 'Your notes are still syncing with Kore Cloud. Try again in a moment.'
  }
}

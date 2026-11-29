import { isAppError } from '../errors'
import { deleteNote, listFiles, readNote, writeNote } from '../graph/commands'
import { subscribeFileChanges } from '../indexing/file-changes'
import type { KoreCloudAccess } from './app'
import { KoreCloud } from './client'
import type { Fetch } from './cloudflare'
import { openLiveChannel } from './live-channel'
import { isNotePath } from './note-rules'
import {
  createCloudSync,
  type CloudSync,
  type CloudSyncFiles,
  type CloudSyncStatus,
} from './sync-engine'
import type { CloudSyncState } from './sync-state'

/**
 * The open vault kept in two-way sync with its Kore Cloud while the app runs
 * (Plan 34, slice 3): the engine's disk side over the graph commands, the
 * watcher feeding it, and the cadence. A local edit goes up
 * {@link PUSH_DELAY_MS} after the last keystroke. Other writers' changes
 * arrive the moment Kore Cloud's live channel announces them; polling is the
 * safety net, every {@link ACTIVE_POLL_MS} while the window is in use with no
 * live channel and every {@link IDLE_POLL_MS} otherwise.
 */

/** Quiet time after a change before it is pushed. */
export const PUSH_DELAY_MS = 300
/** How often other writers' changes are pulled while the app is in use. */
export const ACTIVE_POLL_MS = 3_000
/** How often they are pulled while it sits in the background. */
export const IDLE_POLL_MS = 30_000

export interface VaultCloudSyncOptions {
  access: KoreCloudAccess
  generation: number
  fetch: Fetch
  state: CloudSyncState
  /** True while the user is in the app (focused, visible). */
  isActive: () => boolean
  onStatus: (status: CloudSyncStatus) => void
}

export interface VaultCloudSync {
  confirmDeletions(): Promise<void>
  stop(): void
}

/** The engine's disk side for one vault session; mtimes come from listings and the watcher. */
function vaultFiles(generation: number, mtimes: Map<string, number>): CloudSyncFiles {
  return {
    async list() {
      const files = (await listFiles(generation)).filter(
        (file) => file.placeholder !== true && isNotePath(file.path),
      )
      for (const file of files) {
        mtimes.set(file.path, file.modifiedMs)
      }
      return files.map((file) => ({ path: file.path, modifiedMs: file.modifiedMs }))
    },
    async read(path) {
      try {
        return { source: await readNote(path, generation), modifiedMs: mtimes.get(path) ?? 0 }
      } catch (cause) {
        if (isAppError(cause) && cause.kind === 'notFound') {
          return null
        }
        throw cause
      }
    },
    async write(path, source) {
      // The watcher's echo of this write teaches the engine the file's new mtime.
      await writeNote(path, source, generation)
    },
    async remove(path) {
      // To the OS trash: a deletion that arrives from Kore Cloud stays recoverable here too.
      await deleteNote(path, generation)
    },
  }
}

/** Start syncing the open vault; resolves once the watcher is subscribed. */
export async function startVaultCloudSync(options: VaultCloudSyncOptions): Promise<VaultCloudSync> {
  const mtimes = new Map<string, number>()
  const engine: CloudSync = createCloudSync({
    cloud: new KoreCloud(options.access.url, options.access.key, options.fetch),
    files: vaultFiles(options.generation, mtimes),
    state: options.state,
    role: options.access.role,
    onStatus: options.onStatus,
  })
  let stopped = false
  let live = false
  let pulling: Promise<void> | null = null
  let pullAgain = false
  let pushTimer: ReturnType<typeof setTimeout> | undefined
  let pollTimer: ReturnType<typeof setTimeout> | undefined

  /** One pull at a time; announcements during it fold into one more. */
  function pullSoon(): void {
    if (pulling !== null) {
      pullAgain = true
      return
    }
    pulling = engine.pull().finally(() => {
      pulling = null
      if (pullAgain && !stopped) {
        pullAgain = false
        pullSoon()
      }
    })
  }

  function schedulePoll(): void {
    clearTimeout(pollTimer)
    if (stopped) {
      return
    }
    pollTimer = setTimeout(
      () => {
        pullSoon()
        schedulePoll()
      },
      options.isActive() && !live ? ACTIVE_POLL_MS : IDLE_POLL_MS,
    )
  }

  const unlisten = await subscribeFileChanges((changes) => {
    const paths: string[] = []
    for (const change of changes) {
      if (change.kind === 'remove') {
        mtimes.delete(change.path)
      } else if (change.modifiedMs !== undefined) {
        mtimes.set(change.path, change.modifiedMs)
      }
      paths.push(change.path)
    }
    engine.localChanged(paths)
    clearTimeout(pushTimer)
    pushTimer = setTimeout(() => void engine.flush(), PUSH_DELAY_MS)
  })
  void engine.reconcile().finally(schedulePoll)
  const closeLive = openLiveChannel({
    url: options.access.url,
    key: options.access.key,
    onChange: pullSoon,
    onConnected: (connected) => {
      live = connected
    },
  })

  return {
    confirmDeletions: () => engine.confirmDeletions(),
    stop() {
      stopped = true
      clearTimeout(pushTimer)
      clearTimeout(pollTimer)
      closeLive()
      unlisten()
      engine.stop()
    },
  }
}

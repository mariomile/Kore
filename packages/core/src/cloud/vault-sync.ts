import { isAppError } from '../errors'
import { deleteNote, listFiles, readNote, writeNote } from '../graph/commands'
import { subscribeFileChanges } from '../indexing/file-changes'
import { koreCloudClient, type StoredKoreCloud } from './app'
import type { Fetch } from './cloudflare'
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
 * {@link PUSH_DELAY_MS} after the last keystroke; Kore Cloud is asked for
 * other writers' changes every {@link ACTIVE_POLL_MS} while the window is in
 * use and every {@link IDLE_POLL_MS} otherwise.
 */

/** Quiet time after a change before it is pushed. */
export const PUSH_DELAY_MS = 300
/** How often other writers' changes are pulled while the app is in use. */
export const ACTIVE_POLL_MS = 3_000
/** How often they are pulled while it sits in the background. */
export const IDLE_POLL_MS = 30_000

export interface VaultCloudSyncOptions {
  stored: StoredKoreCloud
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
    cloud: koreCloudClient(options.stored, options.fetch),
    files: vaultFiles(options.generation, mtimes),
    state: options.state,
    onStatus: options.onStatus,
  })
  let stopped = false
  let pushTimer: ReturnType<typeof setTimeout> | undefined
  let pollTimer: ReturnType<typeof setTimeout> | undefined

  function schedulePoll(): void {
    clearTimeout(pollTimer)
    if (stopped) {
      return
    }
    pollTimer = setTimeout(
      () => {
        void engine.pull().finally(schedulePoll)
      },
      options.isActive() ? ACTIVE_POLL_MS : IDLE_POLL_MS,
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

  return {
    confirmDeletions: () => engine.confirmDeletions(),
    stop() {
      stopped = true
      clearTimeout(pushTimer)
      clearTimeout(pollTimer)
      unlisten()
      engine.stop()
    },
  }
}

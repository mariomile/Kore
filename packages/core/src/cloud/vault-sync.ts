import { isAppError } from '../errors'
import { writeAssetStreamed } from '../graph/assets'
import {
  deleteNote,
  listAttachments,
  listFiles,
  readAsset,
  readAssetBinary,
  readNote,
  writeAsset,
  writeNote,
} from '../graph/commands'
import { subscribeFileChanges } from '../indexing/file-changes'
import { hasBinaryIpc } from '../ipc/bridge'
import { base64ToBytes, bytesToBase64 } from '../lib/base64'
import type { KoreCloudAccess } from './app'
import { KoreCloud } from './client'
import { publishVaultLayout } from './layout-publisher'
import { gitAgentWritesRecord } from '../sync/commands'
import type { Fetch } from './cloudflare'
import { isSyncedFilePath } from './file-rules'
import {
  createFileSync,
  type CloudFileDisk,
  type CloudFileState,
  type FileSync,
} from './file-sync-engine'
import { filesInKoreCloud } from './files-in-kore-cloud'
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
  /** What attachment sync remembers (see `file-sync-engine.ts`). */
  fileState: CloudFileState
  /** True while the user is in the app (focused, visible). */
  isActive: () => boolean
  onStatus: (status: CloudSyncStatus) => void
  /**
   * Journal agents' writes for the git backup to commit under each agent
   * (the Mac, whose backup commits every cycle and clears the journal).
   */
  journalAgentWrites: boolean
  /**
   * Publish the vault's layout (`.obsidian/`, `.kore.json`) for the phones,
   * which never receive hidden files: the Mac, and only a layout from the
   * vault's own settings. Needs the layout loaded first, as a graph open does.
   */
  publishLayout: boolean
}

/** Where a finished round left this vault. */
export interface SettledCloudSync {
  notes: CloudSyncStatus
  attachments: CloudSyncStatus
  held: string[]
}

export interface VaultCloudSync {
  confirmDeletions(): Promise<void>
  /**
   * Push every note saved so far, now: for the moments before the app may be
   * suspended or quit (iPhone backgrounding, ⌘Q). Waits for the watcher to
   * report the last saves first. Never throws.
   */
  flushNow(): Promise<void>
  /**
   * Say why this app is about to write a note (a restore), before writing it:
   * its next push carries the reason, and Kore Cloud keeps the text it replaces.
   */
  noteReason(path: string, why: string): void
  /**
   * Once the first full round is over, how each engine's last one ended and the
   * files Kore Cloud holds as they are here ({@link filesInKoreCloud}).
   */
  settled(): Promise<SettledCloudSync>
  stop(): void
}

/** How long the watcher takes to report a save (its debounce, 400 ms, plus margin). */
export const WATCHER_SETTLE_MS = 600

/** The engine's disk side for one vault session; mtimes come from listings and the watcher. */
function vaultFiles(generation: number, mtimes: Map<string, number>): CloudSyncFiles {
  return {
    async list() {
      // Evicted notes stay in the listing, marked: the engine counts them as
      // present (`path-sync.ts`), so iCloud taking bytes off the disk is never a deletion.
      const files = (await listFiles(generation)).filter((file) => isNotePath(file.path))
      for (const file of files) {
        if (file.placeholder !== true) {
          mtimes.set(file.path, file.modifiedMs)
        }
      }
      return files.map((file) => ({
        path: file.path,
        modifiedMs: file.modifiedMs,
        placeholder: file.placeholder === true,
      }))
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

/**
 * The file engine's disk side for one vault session; stats come from listings
 * and the watcher. The first question lists the disk, so a pull that runs
 * before any scan still sees the files that are here.
 */
function vaultAttachments(
  generation: number,
  stats: Map<string, { modifiedMs: number; size: number }>,
): CloudFileDisk {
  let listed: Promise<unknown> | null = null
  async function seen(): Promise<typeof stats> {
    listed ??= list().catch((cause: unknown) => {
      listed = null
      throw cause
    })
    await listed
    return stats
  }
  async function list(): ReturnType<CloudFileDisk['list']> {
    const files = (await listAttachments(generation)).filter((file) => isSyncedFilePath(file.path))
    for (const file of files) {
      if (file.placeholder !== true) {
        stats.set(file.path, { modifiedMs: file.modifiedMs, size: file.size })
      }
    }
    return files.map(({ path, modifiedMs, size, placeholder }) => ({
      path,
      modifiedMs,
      size,
      placeholder: placeholder === true,
    }))
  }
  return {
    list,
    stat: async (path) => (await seen()).get(path) ?? null,
    async spelledOtherwise(path) {
      const files = await seen()
      return (
        !files.has(path) &&
        (['NFC', 'NFD'] as const).some((form) => files.has(path.normalize(form)))
      )
    },
    async read(path) {
      try {
        return hasBinaryIpc()
          ? await readAssetBinary(path, generation)
          : base64ToBytes(await readAsset(path, generation))
      } catch (cause) {
        if (isAppError(cause) && cause.kind === 'notFound') {
          return null
        }
        throw cause
      }
    },
    async write(path, bytes) {
      if ((await seen()).has(path)) {
        // The replaced bytes go to the trash; the streamed write never overwrites.
        await deleteNote(path, generation)
      }
      if (hasBinaryIpc()) {
        await writeAssetStreamed(path, new Blob([bytes]), generation)
      } else {
        await writeAsset(path, bytesToBase64(bytes), generation)
      }
      stats.set(path, { modifiedMs: 0, size: bytes.length })
    },
    async remove(path) {
      await deleteNote(path, generation)
      stats.delete(path)
    },
  }
}

/** One status for both engines: a pause or an outage in either shows. */
function combinedStatus(notes: CloudSyncStatus, files: CloudSyncStatus): CloudSyncStatus {
  for (const state of ['paused', 'offline', 'syncing'] as const) {
    if (notes.state === state) {
      return notes
    }
    if (files.state === state) {
      return files
    }
  }
  return notes
}

/** Start syncing the open vault; resolves once the watcher is subscribed. */
export async function startVaultCloudSync(options: VaultCloudSyncOptions): Promise<VaultCloudSync> {
  const mtimes = new Map<string, number>()
  const stats = new Map<string, { modifiedMs: number; size: number }>()
  const cloud = new KoreCloud(options.access.url, options.access.key, options.fetch)
  let noteStatus: CloudSyncStatus = { state: 'syncing' }
  let fileStatus: CloudSyncStatus = { state: 'idle', syncedAt: null }
  // How each engine's last finished round ended: a poll or the live channel
  // may have started the next one by the time anybody asks.
  let noteOutcome: CloudSyncStatus = noteStatus
  let fileOutcome: CloudSyncStatus = fileStatus
  const report = () => options.onStatus(combinedStatus(noteStatus, fileStatus))
  const reasons = new Map<string, string>()
  const engine: CloudSync = createCloudSync({
    cloud,
    files: vaultFiles(options.generation, mtimes),
    reasons,
    state: options.state,
    role: options.access.role,
    onStatus: (status) => {
      noteStatus = status
      noteOutcome = status.state === 'syncing' ? noteOutcome : status
      report()
    },
    // Attribution must never stop a pull: an unjournaled write is the owner's.
    ...(options.journalAgentWrites && {
      onAgentWrites: (writes) =>
        gitAgentWritesRecord(writes, options.generation).catch(() => undefined),
    }),
  })
  // Its own queue: a large upload never holds a note back.
  const fileEngine: FileSync = createFileSync({
    cloud,
    disk: vaultAttachments(options.generation, stats),
    state: options.fileState,
    role: options.access.role,
    onStatus: (status) => {
      fileStatus = status
      fileOutcome = status.state === 'syncing' ? fileOutcome : status
      report()
    },
  })
  let stopped = false
  let live = false
  let pulling: Promise<void> | null = null
  let pullAgain = false
  let filePulling = false
  let pushTimer: ReturnType<typeof setTimeout> | undefined
  let pollTimer: ReturnType<typeof setTimeout> | undefined

  /** One pull at a time; announcements during it fold into one more. */
  function pullSoon(): void {
    if (pulling !== null) {
      pullAgain = true
      return
    }
    if (!filePulling) {
      // Downloads can outlast many polls: one file pull at a time is enough.
      filePulling = true
      void fileEngine.pull().finally(() => {
        filePulling = false
      })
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
        stats.delete(change.path)
      } else if (change.modifiedMs !== undefined) {
        mtimes.set(change.path, change.modifiedMs)
        if (isSyncedFilePath(change.path)) {
          stats.set(change.path, {
            modifiedMs: change.modifiedMs,
            size: stats.get(change.path)?.size ?? 0,
          })
        }
      }
      paths.push(change.path)
    }
    engine.localChanged(paths)
    fileEngine.localChanged(paths)
    clearTimeout(pushTimer)
    pushTimer = setTimeout(() => {
      void engine.flush()
      void fileEngine.flush()
    }, PUSH_DELAY_MS)
  })
  // Only once sync has started: a failed start leaves no listener behind.
  const stopPublishing = options.publishLayout ? publishVaultLayout(cloud) : () => {}
  // Notes first: attachments start once the notes are in.
  const firstRound = engine
    .reconcile()
    .finally(schedulePoll)
    .finally(() => fileEngine.reconcile())
  const closeLive = openLiveChannel({
    url: options.access.url,
    key: options.access.key,
    onChange: pullSoon,
    onConnected: (connected) => {
      live = connected
    },
  })

  return {
    confirmDeletions: async () => {
      await Promise.all([engine.confirmDeletions(), fileEngine.confirmDeletions()])
    },
    async flushNow() {
      await new Promise((resolve) => setTimeout(resolve, WATCHER_SETTLE_MS))
      // Notes only: an attachment upload can outlast the time iOS grants.
      await engine.flush()
    },
    noteReason(path, why) {
      reasons.set(path, why)
    },
    async settled() {
      await firstRound
      return {
        notes: noteOutcome,
        attachments: fileOutcome,
        held: await filesInKoreCloud(options.generation, {
          notes: options.state,
          files: options.fileState,
        }),
      }
    },
    stop() {
      stopped = true
      stopPublishing()
      clearTimeout(pushTimer)
      clearTimeout(pollTimer)
      closeLive()
      unlisten()
      engine.stop()
      fileEngine.stop()
    },
  }
}

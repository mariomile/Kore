import { createDeletionHold, isMassDeletion } from '../sync/mass-deletion'
import {
  MASS_DELETION_REASON,
  heldPaths,
  type CloudFileApi,
  type CloudFileChange,
  type CloudFileWrite,
  type CloudFileWriteResult,
} from './client'
import { MAX_FILE_BYTES, fileHash, isSyncedFilePath } from './file-rules'
import type { CloudSyncStatus } from './sync-engine'
import { memoryCloudPathState, type CloudPathState } from './sync-state'
import { PUSH_BATCH } from './upload'

/**
 * Two-way sync of a vault's attachments (PDFs, images, audio) with Kore
 * Cloud, beside the notes' engine and with the same guarantees, adapted to
 * files that cannot be merged:
 *
 * - **Byte for byte, stored once.** A file goes up as a blob named by its
 *   SHA-256 (sent only when Kore Cloud lacks it), then its path is pointed
 *   at that blob with a compare-and-swap write.
 * - **Never lose a file.** Kore Cloud keeps every blob it was sent, so a
 *   replaced or deleted file stays recoverable there; a file replaced or
 *   deleted on this disk goes to the trash, never straight away.
 * - **The change not yet in Kore Cloud wins.** A file changed here and
 *   elsewhere keeps this device's bytes at the path (the other version stays
 *   in Kore Cloud). A file deleted here and changed elsewhere comes back.
 *   A device joining with a pairing code holds an older copy of the vault,
 *   so on its first sync Kore Cloud's bytes win and its own copy is trashed,
 *   as for notes.
 * - **No mass deletions**, in either direction, without the user's yes.
 * - Files over {@link MAX_FILE_BYTES} stay on the device.
 * - **Off is quiet.** While the Worker has no R2 (or predates files) the
 *   engine checks again every {@link OFF_RECHECK_MS} and does nothing else.
 *
 * It runs on its own queue, so a large upload never holds back a note.
 */

/** A file as it was when this device and Kore Cloud last agreed on it. */
export interface SyncedFile {
  version: number
  hash: string
  size: number
  /** The local file's mtime when it last held `hash`; spares rereading it. */
  modifiedMs: number
}

/** The host's persistent store for {@link SyncedFile}s and the file feed's cursor. */
export type CloudFileState = CloudPathState<SyncedFile>

/** The disk side, scoped by the host to the open vault. */
export interface CloudFileDisk {
  /** Every attachment that may sync, with its mtime and size. */
  list(): Promise<{ path: string; modifiedMs: number; size: number }[]>
  /** Mtime and size as last seen (listing, watcher), or null when it does not exist. */
  stat(path: string): { modifiedMs: number; size: number } | null
  read(path: string): Promise<Uint8Array<ArrayBuffer> | null>
  /** Put `bytes` at `path`; a file already there goes to the trash first. */
  write(path: string, bytes: Uint8Array<ArrayBuffer>): Promise<void>
  /** Send the file to the trash. */
  remove(path: string): Promise<void>
}

export interface FileSyncOptions {
  cloud: CloudFileApi
  disk: CloudFileDisk
  state: CloudFileState
  role: 'owner' | 'device'
  onStatus?: (status: CloudSyncStatus) => void
  now?: () => number
}

export interface FileSync {
  localChanged(paths: readonly string[]): void
  flush(): Promise<void>
  pull(): Promise<void>
  reconcile(): Promise<void>
  confirmDeletions(): Promise<void>
  stop(): void
}

/** How long a Worker without files is left alone before asking again. */
export const OFF_RECHECK_MS = 5 * 60_000

/** Files moved at once: enough to hide latency, few enough to keep memory flat. */
const PARALLEL = 4

const PAGE = 200
const MAX_PUSH_ROUNDS = 3

/** Run `task` over `items`, at most {@link PARALLEL} at a time. */
async function eachParallel<T>(
  items: readonly T[],
  task: (item: T) => Promise<void>,
): Promise<void> {
  let next = 0
  const worker = async (): Promise<void> => {
    while (next < items.length) {
      const item = items[next] as T
      next += 1
      await task(item)
    }
  }
  await Promise.all(Array.from({ length: Math.min(PARALLEL, items.length) }, worker))
}

/** A write ready to push, with the mtime its bytes were read at. */
interface Outgoing {
  write: CloudFileWrite
  modifiedMs: number
}

export function createFileSync(options: FileSyncOptions): FileSync {
  const { cloud, disk, state } = options
  const now = options.now ?? Date.now
  let synced: Map<string, SyncedFile> | null = null
  const pending = new Set<string>()
  let tail: Promise<void> = Promise.resolve()
  let stopped = false
  let confirmed = false
  let paused: Extract<CloudSyncStatus, { state: 'paused' }> | null = null
  const deletionHold = createDeletionHold()
  /** Set while the Worker has no files: when to ask again. */
  let offUntil: number | null = null
  /** Whether the disk was compared with Kore Cloud since files turned on. */
  let scanned = false

  function emit(status: CloudSyncStatus): void {
    if (!stopped) {
      options.onStatus?.(status)
    }
  }

  function serial(task: () => Promise<void>): Promise<void> {
    const run = tail.then(async () => {
      if (stopped || (offUntil !== null && now() < offUntil)) {
        return
      }
      emit({ state: 'syncing' })
      try {
        await task()
        emit(paused ?? { state: 'idle', syncedAt: offUntil === null ? now() : null })
      } catch (cause) {
        emit({ state: 'offline', message: cause instanceof Error ? cause.message : String(cause) })
      }
    })
    tail = run
    return run
  }

  async function known(): Promise<Map<string, SyncedFile>> {
    synced ??= await state.all()
    return synced
  }

  async function remember(path: string, file: SyncedFile | null): Promise<void> {
    const files = await known()
    if (file === null) {
      files.delete(path)
      await state.delete(path)
    } else {
      files.set(path, file)
      await state.set(path, file)
    }
  }

  /** The local file's hash and mtime, or null when it is gone. */
  async function readLocal(
    path: string,
  ): Promise<{ bytes: Uint8Array<ArrayBuffer>; hash: string; modifiedMs: number } | null> {
    const modifiedMs = disk.stat(path)?.modifiedMs ?? 0
    const bytes = await disk.read(path)
    return bytes === null ? null : { bytes, hash: await fileHash(bytes), modifiedMs }
  }

  /** Whether the local file still holds the bytes last agreed on. */
  async function untouched(path: string, base: SyncedFile): Promise<boolean> {
    const stat = disk.stat(path)
    if (stat !== null && base.modifiedMs !== 0 && stat.modifiedMs === base.modifiedMs) {
      return true
    }
    return (await readLocal(path))?.hash === base.hash
  }

  async function download(path: string, hash: string): Promise<void> {
    await disk.write(path, await cloud.downloadBlob(hash))
  }

  /** What this device would send for `path` now (its blob already uploaded), or undefined. */
  async function outgoing(path: string): Promise<Outgoing | undefined> {
    const base = (await known()).get(path)
    const stat = disk.stat(path)
    if (stat === null) {
      return base === undefined
        ? undefined
        : { write: { path, hash: null, size: 0, baseVersion: base.version }, modifiedMs: 0 }
    }
    if (stat.size > MAX_FILE_BYTES) {
      return undefined
    }
    if (base !== undefined && base.modifiedMs !== 0 && base.modifiedMs === stat.modifiedMs) {
      return undefined
    }
    const local = await readLocal(path)
    if (local === null || local.bytes.length > MAX_FILE_BYTES) {
      return undefined
    }
    if (base?.hash === local.hash) {
      // An echo of a write that already agrees: remember its mtime so scans skip it.
      await remember(path, { ...base, modifiedMs: local.modifiedMs })
      return undefined
    }
    await cloud.uploadBlob(local.hash, local.bytes)
    return {
      write: { path, hash: local.hash, size: local.bytes.length, baseVersion: base?.version ?? 0 },
      modifiedMs: local.modifiedMs,
    }
  }

  /** Settle one result; returns the retry after a lost race. */
  async function settle(
    sent: Outgoing,
    result: CloudFileWriteResult,
  ): Promise<Outgoing | undefined> {
    const { write } = sent
    if (result.status === 'ok') {
      await remember(
        write.path,
        write.hash === null
          ? null
          : {
              version: result.version,
              hash: write.hash,
              size: write.size,
              modifiedMs: sent.modifiedMs,
            },
      )
      return undefined
    }
    if (result.status === 'rejected') {
      if (result.reason === MASS_DELETION_REASON) {
        pending.add(write.path)
      } else {
        console.warn(`Kore Cloud refused ${write.path}: ${result.reason}`)
      }
      return undefined
    }
    const theirs = { version: result.version, hash: result.hash ?? '', size: result.size }
    if (write.hash === null) {
      // Deleted here, changed there: their file comes back.
      if (result.hash !== null) {
        await download(write.path, result.hash)
        await remember(write.path, { ...theirs, modifiedMs: 0 })
      } else {
        await remember(write.path, null)
      }
      return undefined
    }
    if (result.hash === write.hash) {
      await remember(write.path, { ...theirs, modifiedMs: sent.modifiedMs })
      return undefined
    }
    if (result.hash !== null && options.role === 'device' && !(await known()).has(write.path)) {
      // Joining: Kore Cloud's file wins; this device's copy goes to the trash.
      await download(write.path, result.hash)
      await remember(write.path, { ...theirs, modifiedMs: 0 })
      return undefined
    }
    // Changed here and there (or deleted there): this device's bytes win; theirs stay in Kore Cloud.
    return { ...sent, write: { ...write, baseVersion: result.version } }
  }

  async function pushPending(): Promise<void> {
    const taken = [...pending]
    pending.clear()
    try {
      await pushPaths(taken)
    } catch (cause) {
      for (const path of taken) {
        pending.add(path)
      }
      throw cause
    }
  }

  async function pushPaths(paths: readonly string[]): Promise<void> {
    let writes: Outgoing[] = []
    await eachParallel(paths, async (path) => {
      const write = await outgoing(path)
      if (write !== undefined) {
        writes.push(write)
      }
    })
    if (!confirmed) {
      const tracked = (await known()).size
      const { send, held } = deletionHold.split(writes, (sent) => sent.write.hash === null, tracked)
      if (held.length > 0) {
        paused = {
          state: 'paused',
          direction: 'outgoing',
          deleted: held.length,
          tracked,
          paths: held.map((sent) => sent.write.path),
        }
        for (const sent of held) {
          pending.add(sent.write.path)
        }
      }
      writes = send
    }
    /** Deletions Kore Cloud held back in this push. */
    const refused: string[] = []
    for (let round = 0; round < MAX_PUSH_ROUNDS && writes.length > 0; round += 1) {
      const retries: Outgoing[] = []
      for (let start = 0; start < writes.length; start += PUSH_BATCH) {
        const batch = writes.slice(start, start + PUSH_BATCH)
        const response = await cloud.pushFiles(
          batch.map((sent) => sent.write),
          confirmed,
        )
        refused.push(...heldPaths(response.results))
        if (response.paused !== undefined) {
          paused = { state: 'paused', direction: 'outgoing', ...response.paused, paths: refused }
          deletionHold.hold()
        }
        for (const [index, result] of response.results.entries()) {
          const retry = await settle(batch[index] as Outgoing, result)
          if (retry !== undefined) {
            retries.push(retry)
          }
        }
      }
      writes = retries
    }
    for (const sent of writes) {
      pending.add(sent.write.path)
    }
  }

  /** Apply one remote change to disk and memory. */
  async function apply(change: CloudFileChange): Promise<void> {
    const files = await known()
    const base = files.get(change.path)
    if (base !== undefined && base.version >= change.version) {
      return // this device's own write coming back
    }
    const exists = disk.stat(change.path) !== null
    const joining = base === undefined && options.role === 'device'
    const clean = exists && base !== undefined && (await untouched(change.path, base))
    const theirs = { version: change.version, hash: change.hash ?? '', size: change.size }
    if (change.hash === null) {
      if (!exists || clean || joining) {
        if (exists) {
          await disk.remove(change.path)
        }
        await remember(change.path, null)
      } else {
        // Changed here since (or never synced): it stays, and the push recreates it there.
        await remember(change.path, { ...theirs, modifiedMs: 0 })
        pending.add(change.path)
      }
      return
    }
    if (!exists || clean) {
      await download(change.path, change.hash)
      await remember(change.path, { ...theirs, modifiedMs: 0 })
      return
    }
    const local = await readLocal(change.path)
    if (local?.hash === change.hash) {
      await remember(change.path, { ...theirs, modifiedMs: local.modifiedMs })
      return
    }
    if (joining) {
      await download(change.path, change.hash)
      await remember(change.path, { ...theirs, modifiedMs: 0 })
      return
    }
    // Changed here too: this device's bytes win on the next push.
    await remember(change.path, { ...theirs, modifiedMs: 0 })
    pending.add(change.path)
  }

  /** Returns false when the Worker has no files. */
  async function pullAll(): Promise<boolean> {
    let cursor = await state.cursor()
    for (;;) {
      const page = await cloud.fileChanges(cursor, PAGE)
      if (page === null) {
        offUntil = now() + OFF_RECHECK_MS
        return false
      }
      offUntil = null
      const files = await known()
      const removing = page.changes
        .filter((change) => change.hash === null && files.has(change.path))
        .map((change) => change.path)
      if (!confirmed && isMassDeletion(removing.length, files.size)) {
        paused = {
          state: 'paused',
          direction: 'incoming',
          deleted: removing.length,
          tracked: files.size,
          paths: removing,
        }
        return true
      }
      // The feed holds one entry per path, so its changes apply in any order.
      await eachParallel(page.changes, apply)
      cursor = page.cursor
      await state.setCursor(cursor)
      if (!page.more) {
        return true
      }
    }
  }

  async function scan(): Promise<void> {
    const files = await known()
    const onDisk = new Set<string>()
    for (const file of await disk.list()) {
      onDisk.add(file.path)
      if (files.get(file.path)?.modifiedMs !== file.modifiedMs) {
        pending.add(file.path)
      }
    }
    for (const path of files.keys()) {
      if (!onDisk.has(path)) {
        pending.add(path)
      }
    }
  }

  async function sync(withScan: boolean): Promise<void> {
    paused = null
    if (!(await pullAll())) {
      return
    }
    if (withScan || !scanned) {
      await scan()
      scanned = true
    }
    await pushPending()
  }

  return {
    localChanged(paths) {
      for (const path of paths) {
        if (isSyncedFilePath(path)) {
          pending.add(path)
        }
      }
    },
    flush: () =>
      serial(async () => {
        if (offUntil === null) {
          await pushPending()
        }
      }),
    pull: () => serial(() => sync(false)),
    reconcile: () => serial(() => sync(true)),
    confirmDeletions: () =>
      serial(async () => {
        confirmed = true
        deletionHold.release()
        try {
          await sync(false)
        } finally {
          confirmed = false
        }
      }),
    stop() {
      stopped = true
    },
  }
}

/** An in-memory {@link CloudFileState}, for tests and plain-browser dev. */
export function memoryCloudFileState(): CloudFileState {
  return memoryCloudPathState<SyncedFile>()
}

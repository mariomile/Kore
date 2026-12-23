import type { CloudFileApi, CloudFileChange, CloudFileWrite, CloudFileWriteResult } from './client'
import { MAX_FILE_BYTES, fileHash, isSyncedFilePath, otherSpellings } from './file-rules'
import { createPathSync, type CloudSyncStatus, type PathSync } from './path-sync'
import { memoryCloudPathState, type CloudPathState } from './sync-state'

/**
 * Two-way sync of a vault's attachments (PDFs, images, audio) with Kore
 * Cloud, on the same engine as the notes (`path-sync.ts`: one queue, the
 * mass-deletion guard both ways, off-is-quiet) with policy adapted to files
 * that cannot be merged:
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
  /**
   * Every attachment that may sync, with its mtime and size; `placeholder`
   * when only its name is on this disk (evicted to iCloud).
   */
  list(): Promise<{ path: string; modifiedMs: number; size: number; placeholder?: boolean }[]>
  /** Mtime and size, or null when it does not exist. */
  stat(path: string): Promise<{ modifiedMs: number; size: number } | null>
  /**
   * Whether the file at `path` is on this disk only under another of its
   * {@link otherSpellings}: it syncs under the name it has here, and the other
   * one is left alone until that name is deleted.
   */
  spelledOtherwise(path: string): Promise<boolean>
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

/** The attachments' sync; its interface is the engine's. */
export type FileSync = PathSync

export { OFF_RECHECK_MS } from './path-sync'

/** Files moved at once: enough to hide latency, few enough to keep memory flat. */
const PARALLEL = 4

/** A write ready to push, with the mtime its bytes were read at. */
interface Outgoing {
  write: CloudFileWrite
  modifiedMs: number
}

export function createFileSync(options: FileSyncOptions): FileSync {
  const { cloud, disk } = options
  return createPathSync<SyncedFile, Outgoing, CloudFileWriteResult, CloudFileChange>(
    {
      state: options.state,
      onStatus: options.onStatus,
      now: options.now,
      parallel: PARALLEL,
    },
    ({ known, remember, queue }) => {
      /** The local file's hash and mtime, or null when it is gone. */
      async function readLocal(
        path: string,
      ): Promise<{ bytes: Uint8Array<ArrayBuffer>; hash: string; modifiedMs: number } | null> {
        const modifiedMs = (await disk.stat(path))?.modifiedMs ?? 0
        const bytes = await disk.read(path)
        return bytes === null ? null : { bytes, hash: await fileHash(bytes), modifiedMs }
      }

      /** Whether the local file still holds the bytes last agreed on. */
      async function untouched(path: string, base: SyncedFile): Promise<boolean> {
        const stat = await disk.stat(path)
        if (stat !== null && base.modifiedMs !== 0 && stat.modifiedMs === base.modifiedMs) {
          return true
        }
        return (await readLocal(path))?.hash === base.hash
      }

      async function download(path: string, hash: string): Promise<void> {
        await disk.write(path, await cloud.downloadBlob(hash))
      }

      /** With `path` gone from this disk, the file Kore Cloud keeps under another spelling takes its place. */
      async function bringOtherSpelling(path: string): Promise<void> {
        for (const other of otherSpellings(path)) {
          const kept = (await known()).get(other)
          if (kept !== undefined && (await disk.stat(other)) === null) {
            await download(other, kept.hash)
            await remember(other, { ...kept, modifiedMs: 0 })
          }
        }
      }

      return {
        accepts: isSyncedFilePath,
        list: () => disk.list(),
        pathOf: (sent) => sent.write.path,
        isDeletion: (sent) => sent.write.hash === null,
        isCreation: (sent) => sent.write.hash !== null && sent.write.baseVersion === 0,
        push: (batch, confirmed) =>
          cloud.pushFiles(
            batch.map((sent) => sent.write),
            confirmed,
          ),
        changes: (cursor, limit) => cloud.fileChanges(cursor, limit),
        isRemoval: (change) => change.hash === null,
        isMove: (change) => (change.movedTo ?? null) !== null,
        // A joining device trashes a file Kore Cloud deleted even with no agreed bytes.
        removesUntracked: async (change) =>
          options.role === 'device' && (await disk.stat(change.path)) !== null,

        /** What this device would send for `path` now (its blob already uploaded). */
        async outgoing(path) {
          if (await disk.spelledOtherwise(path)) {
            return
          }
          const base = (await known()).get(path)
          const stat = await disk.stat(path)
          if (stat === null) {
            return base === undefined
              ? undefined
              : { write: { path, hash: null, size: 0, baseVersion: base.version }, modifiedMs: 0 }
          }
          if (stat.size > MAX_FILE_BYTES) {
            return
          }
          if (base !== undefined && base.modifiedMs !== 0 && base.modifiedMs === stat.modifiedMs) {
            return
          }
          const local = await readLocal(path)
          if (local === null || local.bytes.length > MAX_FILE_BYTES) {
            return
          }
          if (base?.hash === local.hash) {
            // An echo of a write that already agrees: remember its mtime so scans skip it.
            await remember(path, { ...base, modifiedMs: local.modifiedMs })
            return
          }
          await cloud.uploadBlob(local.hash, local.bytes)
          return {
            write: {
              path,
              hash: local.hash,
              size: local.bytes.length,
              baseVersion: base?.version ?? 0,
            },
            modifiedMs: local.modifiedMs,
          }
        },

        async settle(sent, result) {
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
            return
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
            return
          }
          if (result.hash === write.hash) {
            await remember(write.path, { ...theirs, modifiedMs: sent.modifiedMs })
            return
          }
          if (
            result.hash !== null &&
            options.role === 'device' &&
            !(await known()).has(write.path)
          ) {
            // Joining: Kore Cloud's file wins; this device's copy goes to the trash.
            await download(write.path, result.hash)
            await remember(write.path, { ...theirs, modifiedMs: 0 })
            return
          }
          // Changed here and there (or deleted there): this device's bytes win; theirs stay in Kore Cloud.
          return { ...sent, write: { ...write, baseVersion: result.version } }
        },

        async apply(change) {
          const theirs = { version: change.version, hash: change.hash ?? '', size: change.size }
          if (await disk.spelledOtherwise(change.path)) {
            await remember(change.path, change.hash === null ? null : { ...theirs, modifiedMs: 0 })
            return
          }
          const base = (await known()).get(change.path)
          if (base !== undefined && base.version >= change.version) {
            return // this device's own write coming back
          }
          const exists = (await disk.stat(change.path)) !== null
          const joining = base === undefined && options.role === 'device'
          const clean = exists && base !== undefined && (await untouched(change.path, base))
          if (change.hash === null) {
            if (!exists || clean || joining) {
              if (exists) {
                await disk.remove(change.path)
              }
              await remember(change.path, null)
              await bringOtherSpelling(change.path)
            } else {
              // Changed here since (or never synced): it stays, and the push recreates it there.
              await remember(change.path, { ...theirs, modifiedMs: 0 })
              queue(change.path)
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
          queue(change.path)
        },
      }
    },
  )
}

/** An in-memory {@link CloudFileState}, for tests and plain-browser dev. */
export function memoryCloudFileState(): CloudFileState {
  return memoryCloudPathState<SyncedFile>()
}

import { mergeNoteText } from '../sync/note-merge'
import type { CloudAgentWrite } from '../sync/commands'
import type { CloudChange, CloudSyncApi, CloudWrite, CloudWriteResult } from './client'
import { MAX_SOURCE_BYTES, byteLength, isNotePath, isPrivateSource, noteWrite } from './note-rules'
import { createPathSync, type CloudSyncStatus, type PathSync } from './path-sync'
import type { CloudSyncState, SyncedNote } from './sync-state'

/**
 * Two-way sync between one vault on disk and its Kore Cloud (Plan 34, slice
 * 3). Kore Cloud is the hub: this device pushes a note moments after it
 * changes and pulls what other writers (agents, other devices) changed.
 *
 * Rules:
 * - **Byte for byte.** A note travels as its exact source; nothing is
 *   reformatted on the way.
 * - **Never lose writing.** A note changed on both sides is merged with the
 *   last agreed text as the base (`mergeNoteText`: separate edits all land,
 *   clashing lines keep both versions, properties take the newer value).
 *   A note deleted on one side and edited on the other comes back.
 * - **No mass deletions** and **one thing at a time**: the engine's rules
 *   (`path-sync.ts`), shared with the attachments' sync.
 * - Private notes, notes over 1 MB and hidden folders never leave the device;
 *   a note made private is deleted from Kore Cloud.
 * - **A note both sides hold with no agreed text yet** (the first sync) has
 *   no base to merge from. On the owner's Mac, Kore Cloud's copy came from
 *   this Mac's own upload, so the Mac's text is newer and wins. A device
 *   joining with a pairing code holds an older copy of the vault (from GitHub
 *   or iCloud), so Kore Cloud's text wins, a note deleted there is deleted
 *   here too, and this device's own copy goes to the trash, where it stays
 *   recoverable.
 */

/** The disk side, scoped by the host to the open vault. */
export interface CloudSyncFiles {
  /** Every Markdown note that may sync, with its mtime. */
  list(): Promise<{ path: string; modifiedMs: number }[]>
  /** The note's exact text and mtime, or null when it does not exist. */
  read(path: string): Promise<{ source: string; modifiedMs: number } | null>
  write(path: string, source: string): Promise<void>
  remove(path: string): Promise<void>
}

export type { CloudSyncStatus }

export interface CloudSyncOptions {
  cloud: CloudSyncApi
  files: CloudSyncFiles
  state: CloudSyncState
  /** Who this device is to Kore Cloud; decides first-sync clashes (see above). */
  role: 'owner' | 'device'
  onStatus?: (status: CloudSyncStatus) => void
  /** Notes this engine changed on disk, for the host to reindex at once. */
  onLocalWrites?: (paths: string[]) => void
  /**
   * Agents' writes about to land on disk, heard before they do, so the host
   * can journal them for its backup to commit under each agent. Must not
   * throw.
   */
  onAgentWrites?: (writes: CloudAgentWrite[]) => Promise<void>
  now?: () => number
}

/** The notes' sync; its interface is the engine's (see `path-sync.ts`). */
export type CloudSync = PathSync

export function createCloudSync(options: CloudSyncOptions): CloudSync {
  const { cloud, files } = options
  return createPathSync<SyncedNote, CloudWrite, CloudWriteResult, CloudChange, string>(
    { state: options.state, onStatus: options.onStatus, now: options.now },
    ({ known, remember, queue }) => {
      /**
       * Write (or with null, remove) a note on disk. Its new mtime is learned
       * when the watcher reports the write back (see `outgoing`).
       */
      async function writeLocal(path: string, source: string | null): Promise<void> {
        if (source === null) {
          await files.remove(path)
        } else {
          await files.write(path, source)
        }
        options.onLocalWrites?.([path])
      }

      return {
        accepts: isNotePath,
        list: () => files.list(),
        pathOf: (write) => write.path,
        isDeletion: (write) => write.source === null,
        push: (writes, confirmed) => cloud.push([...writes], confirmed),
        changes: (cursor, limit) => cloud.changes(cursor, limit),
        isRemoval: (change) => change.source === null,

        /** `merged` is text this engine wrote after a merge, sent as it is. */
        async outgoing(path, merged) {
          const base = (await known()).get(path)
          const local = merged !== undefined ? { source: merged } : await files.read(path)
          const shareable =
            local !== null &&
            isNotePath(path) &&
            !isPrivateSource(local.source) &&
            byteLength(local.source) <= MAX_SOURCE_BYTES
          if (!shareable) {
            // Gone, or became private: delete it there. Too large: leave it be.
            const tooLarge = local !== null && byteLength(local.source) > MAX_SOURCE_BYTES
            return base === undefined || tooLarge
              ? undefined
              : { path, source: null, baseVersion: base.version }
          }
          if (base?.source === local.source) {
            if ('modifiedMs' in local && local.modifiedMs !== base.modifiedMs) {
              // An echo of a write that already agrees: remember its mtime so launch scans skip it.
              await remember(path, { ...base, modifiedMs: local.modifiedMs })
            }
            return
          }
          return noteWrite(path, local.source, base?.version ?? 0)
        },

        async settle(write, result) {
          if (result.status === 'ok') {
            if (write.source === null) {
              await remember(write.path, null)
            } else {
              // The mtime only vouches for this text while the file still holds it.
              const local = await files.read(write.path)
              const modifiedMs = local?.source === write.source ? local.modifiedMs : 0
              await remember(write.path, {
                version: result.version,
                source: write.source,
                modifiedMs,
              })
            }
            return
          }
          // Lost a race: someone wrote after the version this device last saw.
          if (write.source === null) {
            // Deleted here, changed there: their writing wins, the note comes back.
            if (result.source !== null) {
              await writeLocal(write.path, result.source)
              await remember(write.path, {
                version: result.version,
                source: result.source,
                modifiedMs: 0,
              })
            }
            return
          }
          if (result.source === null) {
            // Changed here, deleted there: recreate it over the tombstone.
            return { ...write, baseVersion: result.version }
          }
          const base = (await known()).get(write.path)?.source ?? ''
          const merged = mergeNoteText(base, write.source, result.source, 'ours') ?? write.source
          await remember(write.path, {
            version: result.version,
            source: result.source,
            modifiedMs: 0,
          })
          if (merged === result.source) {
            await writeLocal(write.path, merged)
            return
          }
          if (merged !== write.source) {
            await writeLocal(write.path, merged)
          }
          return noteWrite(write.path, merged, result.version)
        },

        /** Tell the host which changes are agents' writes this device has not seen. */
        async beforeApply(changes) {
          const notes = await known()
          const writes = changes.flatMap(({ path, version, author, why }) =>
            author !== null && (notes.get(path)?.version ?? 0) < version
              ? [{ agent: author, path, why: why ?? null }]
              : [],
          )
          if (writes.length > 0) {
            await options.onAgentWrites?.(writes)
          }
        },

        async apply(change) {
          const base = (await known()).get(change.path)
          if (base !== undefined && base.version >= change.version) {
            return // this device's own write coming back
          }
          const local = await files.read(change.path)
          const untouched = local !== null && base !== undefined && local.source === base.source
          if (change.source === null) {
            if (local === null || untouched || (base === undefined && options.role === 'device')) {
              if (local !== null) {
                await writeLocal(change.path, null)
              }
              await remember(change.path, null)
            } else {
              // Edited here since: it stays, and the push recreates it there.
              await remember(change.path, {
                ...(base ?? { source: '', modifiedMs: 0 }),
                version: change.version,
              })
              queue(change.path)
            }
            return
          }
          if (local === null || untouched || local.source === change.source) {
            let modifiedMs = 0
            if (local?.source === change.source) {
              modifiedMs = local.modifiedMs
            } else {
              await writeLocal(change.path, change.source)
            }
            await remember(change.path, {
              version: change.version,
              source: change.source,
              modifiedMs,
            })
            return
          }
          // Changed on both sides.
          if (base === undefined && options.role === 'device') {
            // Joining: Kore Cloud's text wins; this device's copy goes to the trash.
            await writeLocal(change.path, null)
            await writeLocal(change.path, change.source)
            await remember(change.path, {
              version: change.version,
              source: change.source,
              modifiedMs: 0,
            })
            return
          }
          await remember(change.path, {
            version: change.version,
            source: change.source,
            modifiedMs: 0,
          })
          if (base === undefined && change.author === null) {
            // The owner's own earlier upload: this Mac's text is newer.
            queue(change.path)
            return
          }
          const merged =
            mergeNoteText(base?.source ?? '', local.source, change.source, 'theirs') ?? local.source
          if (merged !== local.source) {
            await writeLocal(change.path, merged)
          }
          if (merged !== change.source) {
            queue(change.path, merged)
          }
        },
      }
    },
  )
}

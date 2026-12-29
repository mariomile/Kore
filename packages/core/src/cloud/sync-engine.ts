import { mergeNoteTextKeepingBoth } from '../sync/note-merge'
import type { CloudAgentWrite } from '../sync/commands'
import type { CloudChange, CloudSyncApi, CloudWrite, CloudWriteResult } from './client'
import { MAX_SOURCE_BYTES, byteLength, isNotePath, isPrivateSource, noteWrite } from './note-rules'
import { createPathSync, type CloudSyncStatus, type PathSync } from './path-sync'
import { isSameNote, noteText, pairRenames, type NoteText } from './same-note'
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
 *   a note made private is deleted from Kore Cloud, its kept versions too,
 *   also when it was renamed before the next sync (`same-note.ts`).
 *   Its text on this disk is never replaced by another side's.
 * - **A note both sides hold with no agreed text yet** (the first sync, or
 *   a sync whose memory was lost) has no base to merge from. A device
 *   joining with a pairing code holds an older copy of the vault (from GitHub
 *   or iCloud), so Kore Cloud's text wins, a note deleted there is deleted
 *   here too, and this device's own copy goes to the trash, where it stays
 *   recoverable. On the owner's Mac the newer text wins: the file's mtime
 *   against the time Kore Cloud stored its copy. Either way the losing text
 *   survives: this disk's copy in the trash, Kore Cloud's in its history.
 */

/** The disk side, scoped by the host to the open vault. */
export interface CloudSyncFiles {
  /**
   * Every Markdown note that may sync, with its mtime; `placeholder` when
   * only its name is on this disk (evicted to iCloud).
   */
  list(): Promise<{ path: string; modifiedMs: number; placeholder?: boolean }[]>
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
  /**
   * Why this app wrote a note (a restore), by path: sent with the note's next
   * push, so Kore Cloud keeps the text it replaces, and forgotten once it lands.
   */
  reasons?: Map<string, string>
  now?: () => number
}

/** The notes' sync; its interface is the engine's (see `path-sync.ts`). */
export type CloudSync = PathSync

/** How long one listing of the disk answers "is this note here, and how old?". */
const LISTING_REUSE_MS = 10_000

export function createCloudSync(options: CloudSyncOptions): CloudSync {
  const { cloud, files } = options
  const now = options.now ?? Date.now
  const reasons = options.reasons ?? new Map<string, string>()
  /** A note's write, with the reason this app gave for it, if any. */
  const textWrite = (path: string, source: string, baseVersion: number): CloudWrite => {
    const why = reasons.get(path)
    const write = noteWrite(path, source, baseVersion)
    return why === undefined ? write : { ...write, why }
  }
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

      /**
       * Mtimes from a listing, read only when a note with no agreed text needs
       * one, and reused for {@link LISTING_REUSE_MS} (a first sync asks many times).
       */
      let listed: { at: number; mtimes: Promise<Map<string, number>> } | null = null
      async function diskModifiedMs(path: string): Promise<number | undefined> {
        if (listed === null || now() - listed.at > LISTING_REUSE_MS) {
          listed = {
            at: now(),
            mtimes: files
              .list()
              .then((entries) => new Map(entries.map((entry) => [entry.path, entry.modifiedMs]))),
          }
        }
        return (await listed.mtimes).get(path)
      }

      /**
       * Whether this disk's text is newer than Kore Cloud's copy, for a note
       * both hold with no agreed text. Unknown times (an old Worker, a file
       * not in the listing) keep the rule from before: this Mac's text.
       */
      async function localIsNewer(path: string, change: CloudChange): Promise<boolean> {
        const stored = Date.parse(change.updatedAt ?? '')
        const modifiedMs = await diskModifiedMs(path)
        if (Number.isNaN(stored) || modifiedMs === undefined || modifiedMs === 0) {
          return true
        }
        return modifiedMs >= stored
      }

      /**
       * A note private on this disk meets another side's text: that text joins
       * it here, under the note's own properties, and never goes up. `base` is
       * the text both sides last agreed on.
       */
      async function joinPrivate(
        path: string,
        base: string,
        local: string,
        theirs: string,
      ): Promise<void> {
        const merged = mergeNoteTextKeepingBoth(base, local, theirs, 'ours')
        if (merged !== local) {
          await writeLocal(path, merged)
        }
      }

      /** The private notes on this disk that this sync has met. */
      const privateNotes = new Map<string, NoteText>()
      /**
       * The notes this sync deleted from Kore Cloud, which still keeps their
       * versions: the private one each may be now can be reported after it.
       */
      const deleted = new Map<string, { readonly version: number; readonly text: NoteText }>()

      /** The private note that the one with `text` was renamed to, if any. */
      function renamedTo(text: NoteText): string | undefined {
        return [...privateNotes].find(([, held]) => isSameNote(held, text))?.[0]
      }

      function purge(path: string, baseVersion: number): CloudWrite {
        return { path, source: null, baseVersion, purge: true }
      }

      return {
        accepts: isNotePath,
        list: () => files.list(),
        pathOf: (write) => write.path,
        // A purge takes away nothing: its note is on this disk, private.
        isDeletion: (write) => write.source === null && write.purge !== true,
        isCreation: (write) => write.source !== null && write.baseVersion === 0,
        async renames(deletions, creations) {
          const notes = await known()
          return pairRenames(
            deletions.map(({ path }) => ({ path, source: notes.get(path)?.source ?? '' })),
            creations.map(({ path, source }) => ({ path, source: source ?? '' })),
          )
        },
        push: (writes, confirmed) => cloud.push([...writes], confirmed),
        changes: (cursor, limit) => cloud.changes(cursor, limit),
        isRemoval: (change) => change.source === null,
        isMove: (change) => (change.movedTo ?? null) !== null,
        // A joining device trashes a note Kore Cloud deleted even with no agreed text.
        removesUntracked: async (change) =>
          options.role === 'device' && (await diskModifiedMs(change.path)) !== undefined,

        /** `merged` is text this engine wrote after a merge, sent as it is. */
        async outgoing(path, merged) {
          const base = (await known()).get(path)
          const local = merged !== undefined ? { source: merged } : await files.read(path)
          privateNotes.delete(path)
          if (local === null) {
            return base && { path, source: null, baseVersion: base.version }
          }
          if (isPrivateSource(local.source)) {
            privateNotes.set(path, noteText(local.source))
            return base && purge(path, base.version)
          }
          if (byteLength(local.source) > MAX_SOURCE_BYTES || !isNotePath(path)) {
            return // Too large: leave it be.
          }
          if (base?.source === local.source) {
            // Nothing to send, so no reason to carry to a later write.
            reasons.delete(path)
            if ('modifiedMs' in local && local.modifiedMs !== base.modifiedMs) {
              // An echo of a write that already agrees: remember its mtime so launch scans skip it.
              await remember(path, { ...base, modifiedMs: local.modifiedMs })
            }
            return
          }
          return textWrite(path, local.source, base?.version ?? 0)
        },

        /**
         * A note that lives on as a private one takes along what Kore Cloud
         * has of it at its earlier path. Where another note is now, the one
         * that left goes first: a write over it would leave its text there
         * with nothing to tell where it went.
         */
        async plan(writes) {
          const notes = await known()
          const now = new Map(writes.map((write) => [write.path, write]))
          const later = new Set<string>()
          /** Has `removal` go before the write that brings another note to its path, if any. */
          function vacate(removal: CloudWrite): void {
            const write = now.get(removal.path)
            if (write !== undefined && write.source !== null) {
              later.add(write.path)
            }
            if (write?.purge !== true) {
              now.set(removal.path, removal)
            }
          }
          for (const [path, { version, text }] of deleted) {
            if (renamedTo(text) !== undefined) {
              vacate(purge(path, version))
            }
          }
          const gone: { path: string; source: string }[] = []
          /** Paths a private note took while the one that was there may live on elsewhere. */
          const taken = new Set<string>()
          for (const { path, source } of writes) {
            const base = notes.get(path)
            if (base === undefined) {
              continue
            }
            const text = noteText(base.source)
            const here = source === null ? privateNotes.get(path) : noteText(source)
            if (here !== undefined && isSameNote(here, text)) {
              continue
            }
            gone.push({ path, source: base.source })
            if (renamedTo(text) !== undefined) {
              vacate(purge(path, base.version))
            } else if (privateNotes.has(path)) {
              taken.add(path)
            }
          }
          const left = new Set(gone.map(({ path }) => path))
          const made = writes.flatMap(({ path, source }) =>
            source !== null && (left.has(path) || !notes.has(path)) ? [{ path, source }] : [],
          )
          const renames = pairRenames(gone, made)
          for (const [from, to] of renames) {
            const moved = taken.has(from) ? notes.get(from) : undefined
            if (moved !== undefined) {
              now.set(from, { path: from, source: null, baseVersion: moved.version })
            }
            // Of a row of renames only the last has a free path to go to, or
            // that of a note that is no longer anywhere.
            const emptied = notes.has(to) ? to : from
            const base = notes.get(emptied)
            if (base !== undefined && !(emptied === to && renames.has(to)) && !later.has(to)) {
              vacate({ path: emptied, source: null, baseVersion: base.version })
            }
          }
          // The others go with the write that brings their note to its path.
          for (let found = -1; found < later.size;) {
            found = later.size
            for (const [from, to] of renames) {
              if (later.has(to) && !later.has(from) && now.get(from)?.purge !== true) {
                later.add(from)
                now.delete(from)
              }
            }
          }
          return { now: [...now.values()], later: [...later] }
        },

        async settle(write, result) {
          const base = (await known()).get(write.path)
          if (result.status !== 'conflict') {
            reasons.delete(write.path)
          }
          if (result.status === 'ok') {
            if (write.source === null) {
              await remember(write.path, null)
              if (write.purge === true) {
                deleted.delete(write.path)
              } else if (base !== undefined) {
                deleted.set(write.path, { version: result.version, text: noteText(base.source) })
              }
              return
            }
            deleted.delete(write.path)
            // The mtime only vouches for this text while the file still holds it.
            const local = await files.read(write.path)
            const modifiedMs = local?.source === write.source ? local.modifiedMs : 0
            await remember(write.path, {
              version: result.version,
              source: write.source,
              modifiedMs,
            })
            return
          }
          // Lost a race: someone wrote after the version this device last saw.
          if (write.source === null) {
            if (write.purge === true) {
              if (base === undefined) {
                // Deleted earlier, and another note took the path since.
                deleted.delete(write.path)
                return
              }
              if (result.source !== null) {
                // Made private here, changed there: what they wrote joins it.
                const isHere = privateNotes.has(write.path)
                const path = (isHere ? undefined : renamedTo(noteText(base.source))) ?? write.path
                const local = await files.read(path)
                if (local !== null) {
                  await joinPrivate(path, base.source, local.source, result.source)
                }
              }
              return purge(write.path, result.version)
            }
            if ((await files.read(write.path)) !== null) {
              return // A new note is here, and meets theirs when it goes up.
            }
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
          const agreed = base?.source ?? ''
          const merged = mergeNoteTextKeepingBoth(agreed, write.source, result.source, 'ours')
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
          return textWrite(write.path, merged, result.version)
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
          if (change.source !== null) {
            deleted.delete(change.path)
          }
          const local = await files.read(change.path)
          if (base === undefined && local !== null && isPrivateSource(local.source)) {
            // A private note this device never shared, and another device's
            // note at the same path: neither touches the other (a join would
            // make the push that follows delete theirs from Kore Cloud).
            return
          }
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
          if (isPrivateSource(local.source)) {
            // The push that follows takes it out of Kore Cloud.
            await joinPrivate(change.path, base?.source ?? '', local.source, change.source)
            await remember(change.path, {
              version: change.version,
              source: change.source,
              modifiedMs: 0,
            })
            queue(change.path)
            return
          }
          await remember(change.path, {
            version: change.version,
            source: change.source,
            modifiedMs: 0,
          })
          if (base === undefined) {
            // No agreed text to merge from: a joining device takes Kore
            // Cloud's text, the owner's Mac the newer one. The loser survives.
            if (options.role === 'owner' && (await localIsNewer(change.path, change))) {
              // Kore Cloud keeps the text this push replaces in its history.
              queue(change.path)
            } else {
              // This disk's copy goes to the trash.
              await writeLocal(change.path, null)
              await writeLocal(change.path, change.source)
            }
            return
          }
          const merged = mergeNoteTextKeepingBoth(
            base.source,
            local.source,
            change.source,
            'theirs',
          )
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

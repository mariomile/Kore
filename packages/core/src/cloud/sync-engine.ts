import { createDeletionHold, isMassDeletion } from '../sync/mass-deletion'
import { mergeNoteText } from '../sync/note-merge'
import {
  MASS_DELETION_REASON,
  heldPaths,
  type CloudChange,
  type CloudSyncApi,
  type CloudWrite,
  type CloudWriteResult,
} from './client'
import { MAX_SOURCE_BYTES, byteLength, isNotePath, isPrivateSource, noteWrite } from './note-rules'
import type { CloudAgentWrite } from '../sync/commands'
import type { CloudSyncState, SyncedNote } from './sync-state'
import { PUSH_BATCH } from './upload'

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
 * - **No mass deletions.** Kore Cloud holds back an outgoing wipe until the
 *   user says yes; an incoming one pauses here the same way.
 * - **One thing at a time.** Pushes and pulls run strictly one after another,
 *   so a pull never mistakes this device's own write for someone else's.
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

export type CloudSyncStatus =
  | { state: 'idle'; syncedAt: number | null }
  | { state: 'syncing' }
  | { state: 'offline'; message: string }
  | {
      state: 'paused'
      /** `outgoing`: this device would delete in Kore Cloud; `incoming`: the reverse. */
      direction: 'incoming' | 'outgoing'
      deleted: number
      tracked: number
      /** The notes this device would delete (or, `incoming`, lose), as vault paths. */
      paths: readonly string[]
    }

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

export interface CloudSync {
  /** Notes changed on disk (watcher); pushed on the next {@link CloudSync.flush}. */
  localChanged(paths: readonly string[]): void
  /** Push every pending local change. */
  flush(): Promise<void>
  /** Pull what changed in Kore Cloud, then push anything pending. */
  pull(): Promise<void>
  /** Compare the whole vault with what was last synced (launch, wake), then pull. */
  reconcile(): Promise<void>
  /** The user's yes to a paused mass deletion, in either direction. */
  confirmDeletions(): Promise<void>
  stop(): void
}

/** Push rounds per flush: each lost race merges and retries. */
const MAX_PUSH_ROUNDS = 3

const PAGE = 200

type Pending = { kind: 'local' } | { kind: 'merged'; source: string }

export function createCloudSync(options: CloudSyncOptions): CloudSync {
  const { cloud, files, state } = options
  const now = options.now ?? Date.now
  let synced: Map<string, SyncedNote> | null = null
  /** Paths to push. `merged` carries text this engine wrote after a merge. */
  const pending = new Map<string, Pending>()
  let tail: Promise<void> = Promise.resolve()
  let stopped = false
  let confirmed = false
  let paused: Extract<CloudSyncStatus, { state: 'paused' }> | null = null
  const deletionHold = createDeletionHold()

  function emit(status: CloudSyncStatus): void {
    if (!stopped) {
      options.onStatus?.(status)
    }
  }

  /** Run `task` after every earlier one; failures surface as status, never throw. */
  function serial(task: () => Promise<void>): Promise<void> {
    const run = tail.then(async () => {
      if (stopped) {
        return
      }
      emit({ state: 'syncing' })
      try {
        await task()
        emit(paused ?? { state: 'idle', syncedAt: now() })
      } catch (cause) {
        emit({ state: 'offline', message: cause instanceof Error ? cause.message : String(cause) })
      }
    })
    tail = run
    return run
  }

  async function known(): Promise<Map<string, SyncedNote>> {
    synced ??= await state.all()
    return synced
  }

  async function remember(path: string, note: SyncedNote | null): Promise<void> {
    const notes = await known()
    if (note === null) {
      notes.delete(path)
      await state.delete(path)
    } else {
      notes.set(path, note)
      await state.set(path, note)
    }
  }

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

  /** What this device would send for `path` now, or undefined when nothing. */
  async function outgoing(path: string, entry: Pending): Promise<CloudWrite | undefined> {
    const base = (await known()).get(path)
    const local = entry.kind === 'merged' ? { source: entry.source } : await files.read(path)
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
      return undefined
    }
    return noteWrite(path, local.source, base?.version ?? 0)
  }

  /** Settle one result; returns the retry write after a lost race. */
  async function settle(
    write: CloudWrite,
    result: CloudWriteResult,
  ): Promise<CloudWrite | undefined> {
    if (result.status === 'ok') {
      if (write.source === null) {
        await remember(write.path, null)
      } else {
        // The mtime only vouches for this text while the file still holds it.
        const local = await files.read(write.path)
        const modifiedMs = local?.source === write.source ? local.modifiedMs : 0
        await remember(write.path, { version: result.version, source: write.source, modifiedMs })
      }
      return undefined
    }
    if (result.status === 'rejected') {
      if (result.reason === MASS_DELETION_REASON) {
        pending.set(write.path, { kind: 'local' })
      } else {
        console.warn(`Kore Cloud refused ${write.path}: ${result.reason}`)
      }
      return undefined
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
      return undefined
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
      return undefined
    }
    if (merged !== write.source) {
      await writeLocal(write.path, merged)
    }
    return noteWrite(write.path, merged, result.version)
  }

  async function pushPending(): Promise<void> {
    const taken = [...pending]
    pending.clear()
    try {
      await pushEntries(taken)
    } catch (cause) {
      // Unreachable: keep everything queued. Re-sending a write that did land
      // is a no-op, since it now matches the agreed text.
      for (const [path, entry] of taken) {
        if (!pending.has(path)) {
          pending.set(path, entry)
        }
      }
      throw cause
    }
  }

  async function pushEntries(entries: readonly [string, Pending][]): Promise<void> {
    let writes: CloudWrite[] = []
    for (const [path, entry] of entries) {
      const write = await outgoing(path, entry)
      if (write !== undefined) {
        writes.push(write)
      }
    }
    if (!confirmed) {
      const tracked = (await known()).size
      const { send, held } = deletionHold.split(writes, (write) => write.source === null, tracked)
      if (held.length > 0) {
        paused = {
          state: 'paused',
          direction: 'outgoing',
          deleted: held.length,
          tracked,
          paths: held.map((write) => write.path),
        }
        for (const write of held) {
          pending.set(write.path, { kind: 'local' })
        }
      }
      writes = send
    }
    /** Deletions Kore Cloud held back in this push. */
    const refused: string[] = []
    for (let round = 0; round < MAX_PUSH_ROUNDS && writes.length > 0; round += 1) {
      const retries: CloudWrite[] = []
      for (let start = 0; start < writes.length; start += PUSH_BATCH) {
        const batch = writes.slice(start, start + PUSH_BATCH)
        const response = await cloud.push(batch, confirmed)
        refused.push(...heldPaths(response.results))
        if (response.paused !== undefined) {
          paused = { state: 'paused', direction: 'outgoing', ...response.paused, paths: refused }
          deletionHold.hold()
        }
        for (const [index, result] of response.results.entries()) {
          const retry = await settle(batch[index] as CloudWrite, result)
          if (retry !== undefined) {
            retries.push(retry)
          }
        }
      }
      writes = retries
    }
    for (const write of writes) {
      pending.set(write.path, { kind: 'local' })
    }
  }

  /** Apply one remote change to disk and memory. */
  async function apply(change: CloudChange): Promise<void> {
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
        pending.set(change.path, { kind: 'local' })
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
      await remember(change.path, { version: change.version, source: change.source, modifiedMs })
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
      pending.set(change.path, { kind: 'local' })
      return
    }
    const merged =
      mergeNoteText(base?.source ?? '', local.source, change.source, 'theirs') ?? local.source
    if (merged !== local.source) {
      await writeLocal(change.path, merged)
    }
    if (merged !== change.source) {
      pending.set(change.path, { kind: 'merged', source: merged })
    }
  }

  /** The notes deletions in `page` would remove from this disk. */
  async function removals(page: readonly CloudChange[]): Promise<string[]> {
    const notes = await known()
    return page
      .filter((change) => change.source === null && notes.has(change.path))
      .map((change) => change.path)
  }

  /** Tell the host which changes in `page` are agents' writes this device has not seen. */
  async function announceAgentWrites(page: readonly CloudChange[]): Promise<void> {
    const notes = await known()
    const writes = page.flatMap(({ path, version, author, why }) =>
      author !== null && (notes.get(path)?.version ?? 0) < version
        ? [{ agent: author, path, why: why ?? null }]
        : [],
    )
    if (writes.length > 0) {
      await options.onAgentWrites?.(writes)
    }
  }

  async function pullAll(): Promise<void> {
    let cursor = await state.cursor()
    for (;;) {
      const page = await cloud.changes(cursor, PAGE)
      const removing = await removals(page.changes)
      const tracked = (await known()).size
      if (!confirmed && isMassDeletion(removing.length, tracked)) {
        paused = {
          state: 'paused',
          direction: 'incoming',
          deleted: removing.length,
          tracked,
          paths: removing,
        }
        return
      }
      await announceAgentWrites(page.changes)
      for (const change of page.changes) {
        await apply(change)
      }
      cursor = page.cursor
      await state.setCursor(cursor)
      if (!page.more) {
        return
      }
    }
  }

  async function scan(): Promise<void> {
    const notes = await known()
    const onDisk = new Set<string>()
    for (const file of await files.list()) {
      onDisk.add(file.path)
      if (notes.get(file.path)?.modifiedMs !== file.modifiedMs) {
        pending.set(file.path, { kind: 'local' })
      }
    }
    for (const path of notes.keys()) {
      if (!onDisk.has(path)) {
        pending.set(path, { kind: 'local' })
      }
    }
  }

  return {
    localChanged(paths) {
      for (const path of paths) {
        if (isNotePath(path)) {
          pending.set(path, { kind: 'local' })
        }
      }
    },
    flush: () => serial(pushPending),
    pull: () =>
      serial(async () => {
        paused = null
        await pullAll()
        await pushPending()
      }),
    reconcile: () =>
      serial(async () => {
        paused = null
        await pullAll()
        await scan()
        await pushPending()
      }),
    confirmDeletions: () =>
      serial(async () => {
        confirmed = true
        deletionHold.release()
        paused = null
        try {
          await pullAll()
          await pushPending()
        } finally {
          confirmed = false
        }
      }),
    stop() {
      stopped = true
    },
  }
}

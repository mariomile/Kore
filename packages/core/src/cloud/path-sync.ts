import { errorMessage } from '../errors'
import { createDeletionHold, isMassDeletion, pairMoves } from '../sync/mass-deletion'
import { MASS_DELETION_REASON, heldPaths } from './client'
import type { CloudPathState } from './sync-state'
import { PUSH_BATCH } from './upload'

/**
 * The engine both Kore Cloud syncs run on: notes (`sync-engine.ts`) and
 * attachments (`file-sync-engine.ts`). It owns everything the two share, so
 * each rule exists once:
 *
 * - **One thing at a time.** Tasks run strictly one after another, so a pull
 *   never mistakes this device's own write for someone else's.
 * - **No mass deletions**, in either direction, without the user's yes. An
 *   outgoing wipe is decided as one set by the deletion hold; an incoming one
 *   is counted over the whole pull, and no removal lands before the last
 *   page shows it is no wipe.
 * - **Nothing is dropped.** A push that fails keeps every path queued, a lost
 *   race retries up to {@link MAX_PUSH_ROUNDS} times, and a deletion Kore
 *   Cloud held back stays queued until the user says yes.
 * - **Off is quiet.** While Kore Cloud answers a feed with null (a Worker
 *   without that feed), the engine asks again after {@link OFF_RECHECK_MS}
 *   and does nothing else.
 * - **The first sync compares the whole disk**, whether it is a pull or a
 *   reconcile, so nothing changed while the engine was away is missed.
 * - **A file the OS took off the disk is still there.** A listing entry
 *   marked `placeholder` (iCloud Drive keeps only its name until it is
 *   opened) counts as present and is never pushed, so eviction can never read
 *   as a deletion; only the watcher reporting the file itself can.
 *
 * What a path's write looks like, how a lost race settles and how a remote
 * change lands are the kind's own: it supplies them as a {@link PathSyncKind}.
 */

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
      /** The paths this device would delete (or, `incoming`, lose), as vault paths. */
      paths: readonly string[]
    }

/** The sync's interface to its host, the same for every kind. */
export interface PathSync {
  /** Paths changed on disk (watcher); pushed on the next {@link PathSync.flush}. */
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

/** A page of a Kore Cloud feed. */
export interface PathFeedPage<Change> {
  changes: readonly Change[]
  cursor: number
  more: boolean
}

/** A push's results; `paused` when Kore Cloud held deletions back. */
export interface PathPushResponse<Result> {
  results: readonly Result[]
  paused?: { deleted: number; tracked: number }
}

/** The fields of a write result the engine reads; the rest is the kind's. */
export type PathWriteResult =
  | { path: string; status: 'ok' | 'conflict' }
  | { path: string; status: 'rejected'; reason: string }

/** What a kind gets from the engine: the agreed state and the push queue. */
export interface PathSyncStore<Synced, Hint> {
  /** Every path as this device and Kore Cloud last agreed on it. */
  known(): Promise<Map<string, Synced>>
  /** Record (or with null, forget) what both sides agree on for `path`. */
  remember(path: string, synced: Synced | null): Promise<void>
  /** Push `path` on the next flush; `hint` travels to {@link PathSyncKind.outgoing}. */
  queue(path: string, hint?: Hint): void
}

/** One kind of path (notes, attachments): its transport and its policy. */
export interface PathSyncKind<
  Out,
  Result extends PathWriteResult,
  Change extends { path: string },
  Hint,
> {
  /** Whether a watcher-reported path belongs to this kind. */
  accepts(path: string): boolean
  /**
   * Every local path that may sync, with its mtime (for scans);
   * `placeholder` when only its name is on this disk (iCloud eviction).
   */
  list(): Promise<readonly { path: string; modifiedMs: number; placeholder?: boolean }[]>
  /** What this device would send for `path` now, or undefined when nothing. */
  outgoing(path: string, hint: Hint | undefined): Promise<Out | undefined>
  /**
   * What goes in place of `outs`, seen together: some `now`, and the paths
   * that are asked again ({@link PathSyncKind.outgoing}) once those are in.
   */
  plan?(outs: readonly Out[]): Promise<{ now: readonly Out[]; later: readonly string[] }>
  pathOf(out: Out): string
  /** Whether `out` takes away what may be nowhere else, so many wait for a yes. */
  isDeletion(out: Out): boolean
  /** A path new to Kore Cloud: with a deletion of the same name, a move. */
  isCreation(out: Out): boolean
  /** The moves told by more than a name, deleted path → created path. */
  renames?(deletions: readonly Out[], creations: readonly Out[]): Promise<Map<string, string>>
  push(outs: readonly Out[], confirmed: boolean): Promise<PathPushResponse<Result>>
  /**
   * Settle an `ok` or `conflict` result (the engine handles `rejected`);
   * returns the retry after a lost race.
   */
  settle(out: Out, result: Exclude<Result, { status: 'rejected' }>): Promise<Out | undefined>
  /** A feed page, or null while Kore Cloud has no such feed. */
  changes(cursor: number, limit: number): Promise<PathFeedPage<Change> | null>
  /** Whether `change` removes the path from this device. */
  isRemoval(change: Change): boolean
  /** Whether a removal is half of a move (Kore Cloud saw it recreated elsewhere). */
  isMove(change: Change): boolean
  /**
   * Whether a removal of a path this device never agreed on would still take
   * a file off this disk (a device joining trashes what Kore Cloud deleted),
   * so the mass-deletion guard counts it too. Absent: never.
   */
  removesUntracked?(change: Change): Promise<boolean>
  /** Heard once per page, before any of it lands. Must not throw. */
  beforeApply?(changes: readonly Change[]): Promise<void>
  /** Apply one remote change to disk and memory. */
  apply(change: Change): Promise<void>
}

export interface PathSyncOptions<Synced> {
  state: CloudPathState<Synced>
  onStatus?: ((status: CloudSyncStatus) => void) | undefined
  now?: (() => number) | undefined
  /** Paths read or applied at once; 1 runs them in order. */
  parallel?: number
}

/** How long a feed that answered null (a Worker without it) is left alone before asking again. */
export const OFF_RECHECK_MS = 5 * 60_000

/** Push rounds per flush: each lost race settles and retries. */
export const MAX_PUSH_ROUNDS = 3

const PAGE = 200

/**
 * `outs` in pushes of at most {@link PUSH_BATCH}, each move's deletion in the
 * same push as its creation, so Kore Cloud sees the pair and counts no loss.
 */
function pushBatches<Out>(
  outs: readonly Out[],
  pathOf: (out: Out) => string,
  moves: ReadonlyMap<string, string>,
): Out[][] {
  const paths = new Set(outs.map(pathOf))
  /** Creation path → the deletion that goes with it. */
  const deletionOf = new Map<string, Out>()
  for (const out of outs) {
    const to = moves.get(pathOf(out))
    if (to !== undefined && paths.has(to)) {
      deletionOf.set(to, out)
    }
  }
  const paired = new Set(deletionOf.values())
  const units = outs
    .filter((out) => !paired.has(out))
    .map((out) => {
      const deletion = deletionOf.get(pathOf(out))
      return deletion === undefined ? [out] : [out, deletion]
    })
  const batches: Out[][] = []
  let batch: Out[] = []
  for (const unit of units) {
    if (batch.length + unit.length > PUSH_BATCH) {
      batches.push(batch)
      batch = []
    }
    batch.push(...unit)
  }
  if (batch.length > 0) {
    batches.push(batch)
  }
  return batches
}

/** Run `task` over `items`, at most `limit` at a time. */
async function eachParallel<T>(
  items: readonly T[],
  limit: number,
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
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker))
}

type Paused = Extract<CloudSyncStatus, { state: 'paused' }>

export function createPathSync<
  Synced extends { modifiedMs: number },
  Out,
  Result extends PathWriteResult,
  Change extends { path: string },
  Hint = never,
>(
  options: PathSyncOptions<Synced>,
  makeKind: (store: PathSyncStore<Synced, Hint>) => PathSyncKind<Out, Result, Change, Hint>,
): PathSync {
  const { state } = options
  const now = options.now ?? Date.now
  const parallel = options.parallel ?? 1
  let synced: Map<string, Synced> | null = null
  /** Paths to push, with the kind's hint for each. */
  const pending = new Map<string, Hint | undefined>()
  let tail: Promise<void> = Promise.resolve()
  let stopped = false
  /** The direction of the pause the user said yes to, while that yes is being carried out. */
  let confirmed: Paused['direction'] | null = null
  let paused: Paused | null = null
  const deletionHold = createDeletionHold()
  /** Set while Kore Cloud has no feed for this kind: when to ask again. */
  let offUntil: number | null = null
  /** Whether the disk was compared with Kore Cloud since the feed answered. */
  let scanned = false
  /**
   * Paths the last listing found evicted (name only, bytes in iCloud): never
   * pushed, since reading one may find nothing, until the watcher reports
   * the path itself (it came back, or the user really deleted it).
   */
  const evicted = new Set<string>()

  async function known(): Promise<Map<string, Synced>> {
    synced ??= await state.all()
    return synced
  }

  const store: PathSyncStore<Synced, Hint> = {
    known,
    async remember(path, value) {
      const records = await known()
      if (value === null) {
        records.delete(path)
        await state.delete(path)
      } else {
        records.set(path, value)
        await state.set(path, value)
      }
    },
    queue(path, hint) {
      pending.set(path, hint)
    },
  }
  const kind = makeKind(store)

  function emit(status: CloudSyncStatus): void {
    if (!stopped) {
      options.onStatus?.(status)
    }
  }

  /** Run `task` after every earlier one; failures surface as status, never throw. */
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
        emit({ state: 'offline', message: errorMessage(cause) })
      }
    })
    tail = run
    return run
  }

  async function settle(out: Out, result: Result): Promise<Out | undefined> {
    if (result.status === 'rejected') {
      const path = kind.pathOf(out)
      if (result.reason === MASS_DELETION_REASON) {
        store.queue(path)
      } else {
        console.warn(`Kore Cloud refused ${path}: ${result.reason}`)
      }
      return undefined
    }
    return await kind.settle(out, result as Exclude<Result, { status: 'rejected' }>)
  }

  async function pushPending(): Promise<void> {
    if (paused?.direction === 'incoming') {
      return // nothing goes up while an incoming wipe waits: this disk is not settled yet
    }
    const taken = [...pending]
    pending.clear()
    try {
      await pushEntries(taken)
    } catch (cause) {
      // Unreachable: keep everything queued. Re-sending a write that did land
      // is a no-op, since it now matches the agreed state.
      for (const [path, hint] of taken) {
        if (!pending.has(path)) {
          pending.set(path, hint)
        }
      }
      throw cause
    }
  }

  async function pushEntries(entries: readonly [string, Hint | undefined][]): Promise<void> {
    let left = entries
    for (let round = 0; round < MAX_PUSH_ROUNDS && left.length > 0; round += 1) {
      left = (await pushNow(left)).map((path) => [path, undefined])
    }
    for (const [path] of left) {
      store.queue(path)
    }
  }

  /** Push what the kind has for `entries`; returns the paths that go after these. */
  async function pushNow(
    entries: readonly [string, Hint | undefined][],
  ): Promise<readonly string[]> {
    let outs: Out[] = []
    const present = entries.filter(([path]) => !evicted.has(path))
    await eachParallel(present, parallel, async ([path, hint]) => {
      const out = await kind.outgoing(path, hint)
      if (out !== undefined) {
        outs.push(out)
      }
    })
    const plan = await kind.plan?.(outs)
    outs = [...(plan?.now ?? outs)]
    // A move deletes a path and creates another: nothing is lost, so the guard
    // leaves it out of its count.
    const deletions = outs.filter((out) => kind.isDeletion(out))
    const creations = outs.filter((out) => kind.isCreation(out))
    const moves = pairMoves(
      deletions.map((out) => kind.pathOf(out)),
      creations.map((out) => kind.pathOf(out)),
      await kind.renames?.(deletions, creations),
    )
    if (confirmed !== 'outgoing') {
      const tracked = (await known()).size
      const { send, held } = deletionHold.split(
        outs,
        (out) => kind.isDeletion(out) && !moves.has(kind.pathOf(out)),
      )
      if (held.length > 0) {
        paused = {
          state: 'paused',
          direction: 'outgoing',
          deleted: held.length,
          tracked,
          paths: held.map((out) => kind.pathOf(out)),
        }
        for (const out of held) {
          store.queue(kind.pathOf(out))
        }
      }
      outs = send
    }
    /** Deletions Kore Cloud held back in this push. */
    const refused: string[] = []
    for (let round = 0; round < MAX_PUSH_ROUNDS && outs.length > 0; round += 1) {
      const retries: Out[] = []
      for (const batch of pushBatches(outs, (out) => kind.pathOf(out), moves)) {
        const response = await kind.push(batch, confirmed === 'outgoing')
        refused.push(...heldPaths(response.results))
        if (response.paused !== undefined) {
          paused = { state: 'paused', direction: 'outgoing', ...response.paused, paths: refused }
          deletionHold.hold()
        }
        for (const [index, result] of response.results.entries()) {
          const retry = await settle(batch[index] as Out, result)
          if (retry !== undefined) {
            retries.push(retry)
          }
        }
      }
      outs = retries
    }
    for (const out of outs) {
      store.queue(kind.pathOf(out))
    }
    return plan?.later ?? []
  }

  /** Returns false while Kore Cloud has no feed for this kind. */
  async function pullAll(): Promise<boolean> {
    let cursor = await state.cursor()
    // A wipe split over many pages is still one wipe: removals add up over
    // the whole pull, against what this device tracked when it began, and
    // none lands until the last page shows the pull is no wipe. Applying them
    // page by page let the rest of a wipe through after the pause: the
    // cursor had moved past the pages already applied (found 2026-12-16).
    const removals: Change[] = []
    const losing: string[] = []
    let trackedAtStart: number | null = null
    for (;;) {
      const page = await kind.changes(cursor, PAGE)
      if (page === null) {
        offUntil = now() + OFF_RECHECK_MS
        return false
      }
      offUntil = null
      const records = await known()
      const updates: Change[] = []
      let untracked = 0
      for (const change of page.changes) {
        if (!kind.isRemoval(change)) {
          updates.push(change)
          continue
        }
        removals.push(change)
        if (kind.isMove(change)) {
          continue
        }
        if (records.has(change.path)) {
          losing.push(change.path)
        } else if ((await kind.removesUntracked?.(change)) === true) {
          losing.push(change.path)
          untracked += 1
        }
      }
      // Files this disk holds but never agreed on count as tracked too.
      trackedAtStart ??= records.size
      trackedAtStart += untracked
      if (confirmed !== 'incoming' && isMassDeletion(losing.length)) {
        paused = {
          state: 'paused',
          direction: 'incoming',
          deleted: losing.length,
          tracked: trackedAtStart,
          paths: losing,
        }
        return true
      }
      await kind.beforeApply?.(page.changes)
      // A feed holds one entry per path, so its changes apply in any order.
      await eachParallel(updates, parallel, (change) => kind.apply(change))
      // Past a removal still waiting, the saved cursor stays put, so a pull
      // that pauses later reads that removal again (updates reapply as no-ops).
      if (removals.length === 0) {
        await state.setCursor(page.cursor)
      }
      cursor = page.cursor
      if (!page.more) {
        break
      }
    }
    await eachParallel(removals, parallel, (change) => kind.apply(change))
    await state.setCursor(cursor)
    return true
  }

  async function scan(): Promise<void> {
    const records = await known()
    const onDisk = new Set<string>()
    evicted.clear()
    for (const file of await kind.list()) {
      onDisk.add(file.path)
      if (file.placeholder === true) {
        evicted.add(file.path)
        continue
      }
      if (records.get(file.path)?.modifiedMs !== file.modifiedMs) {
        store.queue(file.path)
      }
    }
    for (const path of records.keys()) {
      if (!onDisk.has(path)) {
        store.queue(path)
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
        if (kind.accepts(path)) {
          evicted.delete(path)
          store.queue(path)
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
    // The yes covers the pause the user saw, in that direction only.
    confirmDeletions: () =>
      serial(async () => {
        const shown = paused?.direction ?? null
        if (shown === null) {
          return
        }
        confirmed = shown
        try {
          if (shown === 'outgoing') {
            // The approved deletions go first, so a pause that the pull may
            // raise next (the other direction) cannot hold them back again.
            deletionHold.release()
            paused = null
            await pushPending()
          }
          await sync(false)
        } finally {
          confirmed = null
        }
      }),
    stop() {
      stopped = true
    },
  }
}

/**
 * The mass-deletion guard (Plan 12 sync policy): a merge or push that would
 * delete much of the vault pauses for the user's yes instead of running. An
 * agent once pushed a commit holding only the two files it touched; merged
 * and pushed back unchecked, it deleted most notes on every device.
 */
import type { SyncDeletions } from './commands'

/**
 * A merge or push that would delete at least this many files waits for the
 * user's yes, whatever the vault's size. It was 100 files or a quarter of the
 * vault until a device trickled hundreds of notes away in waves that each got
 * under it; every app now stops at 20.
 */
const MASS_DELETION_FILES = 20

/** A merge (`incoming`) or push (`outgoing`) paused before a mass deletion. */
export class MassDeletionError extends Error {
  constructor(direction: 'incoming' | 'outgoing', deleted: number, tracked: number) {
    const share = `${deleted.toLocaleString('en-US')} of ${tracked.toLocaleString('en-US')} files`
    super(
      direction === 'incoming'
        ? `Sync paused: changes from another device would delete ${share} here. Nothing has been deleted.`
        : `Sync paused: this device would delete ${share} on your other devices. Nothing has been uploaded.`,
    )
  }
}

/**
 * Whether deleting `deleted` files needs the user's yes. Shared by git sync
 * and Kore Cloud, which applies it on the server to every writer.
 */
export function isMassDeletion(deleted: number): boolean {
  return deleted >= MASS_DELETION_FILES
}

/** A path's file name, its folders dropped: what moving a folder keeps. */
export function fileName(path: string): string {
  return path.slice(path.lastIndexOf('/') + 1)
}

/**
 * The deletions in a set of writes that are half of a move: the same set
 * creates a file of the same name in another folder, as moving or renaming
 * a folder does. Each creation pairs with one deletion; deleted path →
 * created path. A move takes nothing away, so the guard leaves moves out of
 * its count (renaming a folder of 100 notes once paused sync, 2026-12-13).
 * `known` are the moves told by more than a name, which come first.
 */
export function pairMoves(
  deleted: readonly string[],
  created: readonly string[],
  known: ReadonlyMap<string, string> = new Map(),
): Map<string, string> {
  const moves = new Map(known)
  const taken = new Set(known.values())
  const byName = new Map<string, string[]>()
  for (const path of created) {
    if (taken.has(path)) {
      continue
    }
    const name = fileName(path)
    const paths = byName.get(name)
    if (paths === undefined) {
      byName.set(name, [path])
    } else {
      paths.push(path)
    }
  }
  for (const path of deleted) {
    if (moves.has(path)) {
      continue
    }
    const target = byName.get(fileName(path))?.shift()
    if (target !== undefined) {
      moves.set(path, target)
    }
  }
  return moves
}

/** Throw {@link MassDeletionError} when `direction`'s deletions need the user's yes. */
export function assertNoMassDeletion(
  direction: 'incoming' | 'outgoing',
  counts: SyncDeletions,
): void {
  const deleted = counts[direction]
  if (isMassDeletion(deleted)) {
    throw new MassDeletionError(direction, deleted, counts.tracked)
  }
}

/**
 * A device's outgoing deletions, decided as one set. When the set is a mass
 * deletion, or Kore Cloud has already held some back, every deletion stays on
 * the device until the user says yes. Without this, batches sent one by one
 * get under the server's guard piecemeal, and a device retrying held
 * deletions passes just under the threshold more each time the server's one-hour
 * window frees up: a slow wipe instead of a pause.
 */
export interface DeletionHold {
  /** Split `writes` into what may go now and the deletions kept back. */
  split<Write>(
    writes: readonly Write[],
    isDeletion: (write: Write) => boolean,
  ): { send: Write[]; held: Write[] }
  /** Kore Cloud held deletions back: keep holding until {@link DeletionHold.release}. */
  hold(): void
  /** The user's yes. */
  release(): void
}

export function createDeletionHold(): DeletionHold {
  let holding = false
  return {
    split(writes, isDeletion) {
      const held = writes.filter(isDeletion)
      if (held.length === 0 || (!holding && !isMassDeletion(held.length))) {
        return { send: [...writes], held: [] }
      }
      holding = true
      return { send: writes.filter((write) => !isDeletion(write)), held }
    },
    hold() {
      holding = true
    },
    release() {
      holding = false
    },
  }
}

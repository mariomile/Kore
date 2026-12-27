import type { Receipt } from './receipts'

/**
 * What the calls of one batch wrote so far. A caller names the revision of a
 * note it read before the batch, and the batch's own writes have left that
 * one behind by the time a later operation gets to the note.
 */

/** The revisions between which only the batch wrote to a note. */
interface OwnWrite {
  readonly from: number
  readonly to: number
}

/** By the path each note is at now. */
export type OwnWrites = Map<string, OwnWrite>

/** Add every note the call that left `receipt` wrote, now or when the batch was sent before. */
export function addOwnWrites(own: OwnWrites, receipt: Receipt): void {
  const { path, previousRevision, revision, movedFrom = path, alsoWrote } = receipt
  const add = (source: string, target: string, before: number, to: number): void => {
    const earlier = own.get(source)
    own.set(target, { from: earlier?.to === before ? earlier.from : before, to })
  }
  add(movedFrom, path, previousRevision, revision)
  for (const other of alsoWrote) {
    add(other.path, other.path, other.revision - 1, other.revision)
  }
}

/**
 * Whether the note at `path`, now at `revision`, is as the caller read it at
 * `expected`, but for the batch's own writes. A moved note counts its
 * revisions anew, so the one read may come round again in someone else's
 * hands: once the batch wrote to the note, only its own last one will do.
 */
export function isAsRead(
  own: OwnWrites | undefined,
  path: string,
  expected: number,
  revision: number,
): boolean {
  const write = own?.get(path)
  return revision === (write?.from === expected ? write.to : expected)
}

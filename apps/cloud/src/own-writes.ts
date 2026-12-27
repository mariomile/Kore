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
  /** The batch moved the note, which counts its revisions anew since. */
  readonly isMoved: boolean
}

/** By the path each note is at now. */
export type OwnWrites = Map<string, OwnWrite>

/** Add every note the call that left `receipt` wrote, now or when the batch was sent before. */
export function addOwnWrites(own: OwnWrites, receipt: Receipt): void {
  const { path, previousRevision, revision, movedFrom = path, alsoWrote } = receipt
  const add = (source: string, target: string, before: number, to: number): void => {
    const earlier = own.get(source)
    own.set(target, {
      from: earlier?.to === before ? earlier.from : before,
      to,
      isMoved: source !== target || earlier?.isMoved === true,
    })
  }
  add(movedFrom, path, previousRevision, revision)
  for (const other of alsoWrote) {
    add(other.path, other.path, other.revision - 1, other.revision)
  }
}

/**
 * Whether the note at `path`, now at `revision`, is as the caller read it at
 * `expected`, but for the batch's own writes. A moved note counts its
 * revisions anew, so the number read may come round again over someone else's
 * change: of one the batch moved, only the revision it was moved from will do.
 */
export function isAsRead(
  own: OwnWrites | undefined,
  path: string,
  expected: number,
  revision: number,
): boolean {
  const write = own?.get(path)
  if (write?.from === expected) {
    return revision === write.to
  }
  return revision === expected && write?.isMoved !== true
}

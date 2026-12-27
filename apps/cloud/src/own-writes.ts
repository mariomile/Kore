import type { Receipt } from './receipts'

/** The revisions between which only the batch wrote to a note. */
interface OwnWrite {
  /** Null when someone else wrote to the note after the batch moved it: no revision read before will do. */
  readonly from: number | null
  readonly to: number
  /** The batch moved the note, which counts its revisions anew since. */
  readonly isMoved: boolean
}

/**
 * What the calls of one batch wrote so far. A caller names the revision of a
 * note it read before the batch, and the batch's own writes have left that
 * one behind by the time a later operation gets to the note.
 */
export class OwnWrites {
  /** By the path each note is at now. */
  readonly #writes = new Map<string, OwnWrite>()
  readonly #receipts = new Set<string>()

  /** Add every note the call that left `receipt` wrote, now or when the batch was sent before. */
  add(receipt: Receipt): void {
    if (this.#receipts.has(receipt.id)) {
      return
    }
    this.#receipts.add(receipt.id)
    const { path, previousRevision, revision, movedFrom = path, alsoWrote } = receipt
    this.#addWrite(movedFrom, path, previousRevision, revision)
    for (const other of alsoWrote) {
      this.#addWrite(other.path, other.path, other.revision - 1, other.revision)
    }
  }

  #addWrite(source: string, target: string, before: number, to: number): void {
    const {
      from,
      to: last,
      isMoved,
    } = this.#writes.get(source) ?? { from: before, to: before, isMoved: false }
    this.#writes.set(target, {
      from: last === before ? from : isMoved ? null : before,
      to,
      isMoved: isMoved || source !== target,
    })
  }

  /**
   * Whether the note at `path`, now at `revision`, is as the caller read it at
   * `expected`, but for the batch's own writes. A moved note counts its
   * revisions anew, so the number read may come round again over someone
   * else's change: of one the batch moved, only the revision it was moved from
   * will do.
   */
  isAsRead(path: string, expected: number, revision: number): boolean {
    const write = this.#writes.get(path)
    if (write?.from === expected) {
      return revision === write.to
    }
    return revision === expected && write?.isMoved !== true
  }
}

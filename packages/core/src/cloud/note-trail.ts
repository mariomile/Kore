import type { CloudWrite } from './client'
import { isSameNote, noteText, pairRenames, type NoteText } from './same-note'
import type { SyncedNote } from './sync-state'

/**
 * Where the notes of one sync went. A note that lives on as a private one
 * takes along what Kore Cloud has of it at its earlier path, so a sync keeps in
 * mind the private notes it met and the notes it deleted (`same-note.ts` tells
 * which are one), and puts the writes of notes that swapped paths in order.
 */

/** The writes that go `now`, and the paths asked again once those are in. */
export interface PushPlan {
  readonly now: readonly CloudWrite[]
  readonly later: readonly string[]
}

type KnownNotes = ReadonlyMap<string, SyncedNote>

export interface NoteTrail {
  /** Note the text of the private note this disk has at `path`; null when it has none there. */
  setPrivate(path: string, source: string | null): void
  hasPrivate(path: string): boolean
  /** Where the note that had the text `source` is now, when it is a private one. */
  privateNoteOf(source: string): string | undefined
  /**
   * Remember a note this sync deleted from Kore Cloud, which still keeps its
   * versions: the private one it may be now can be reported after it.
   */
  addDeleted(path: string, version: number, source: string): void
  forgetDeleted(path: string): void
  /**
   * `writes` in an order that loses nothing. Where another note is now, the
   * one that left goes first: a write over it would leave its text there with
   * nothing to tell where it went. `known` is what Kore Cloud has.
   */
  plan(writes: readonly CloudWrite[], known: KnownNotes): PushPlan
}

/** The deletion of a note that became private: its kept versions go too. */
export function purge(path: string, baseVersion: number): CloudWrite {
  return { path, source: null, baseVersion, purge: true }
}

/** The writes of one push, some of them held back for the next one. */
class PushOrder {
  readonly #now: Map<string, CloudWrite>
  readonly #later = new Set<string>()

  constructor(writes: readonly CloudWrite[]) {
    this.#now = new Map(writes.map((write) => [write.path, write]))
  }

  get plan(): PushPlan {
    return { now: [...this.#now.values()], later: [...this.#later] }
  }

  put(write: CloudWrite): void {
    this.#now.set(write.path, write)
  }

  isLater(path: string): boolean {
    return this.#later.has(path)
  }

  /** Has `removal` go before the write that brings another note to its path, if any. */
  vacate(removal: CloudWrite): void {
    const write = this.#now.get(removal.path)
    if (write !== undefined && write.source !== null) {
      this.#later.add(write.path)
    }
    if (write?.purge !== true) {
      this.put(removal)
    }
  }

  /** A deletion goes with the write that brings its note to its new path, when that one waits. */
  holdBack(renames: ReadonlyMap<string, string>): void {
    for (let found = -1; found < this.#later.size;) {
      found = this.#later.size
      for (const [from, to] of renames) {
        if (this.isLater(to) && !this.isLater(from) && this.#now.get(from)?.purge !== true) {
          this.#later.add(from)
          this.#now.delete(from)
        }
      }
    }
  }
}

export function createNoteTrail(): NoteTrail {
  const privateNotes = new Map<string, NoteText>()
  const deleted = new Map<string, { readonly version: number; readonly text: NoteText }>()

  function renamedTo(text: NoteText): string | undefined {
    return [...privateNotes].find(([, held]) => isSameNote(held, text))?.[0]
  }

  /** Whether the note Kore Cloud has at the path of `write` is still the one there after it. */
  function stays({ path, source }: CloudWrite, text: NoteText): boolean {
    const here = source === null ? privateNotes.get(path) : noteText(source)
    return here !== undefined && isSameNote(here, text)
  }

  return {
    setPrivate(path, source) {
      if (source === null) {
        privateNotes.delete(path)
      } else {
        privateNotes.set(path, noteText(source))
      }
    },
    hasPrivate: (path) => privateNotes.has(path),
    privateNoteOf: (source) => renamedTo(noteText(source)),
    addDeleted(path, version, source) {
      deleted.set(path, { version, text: noteText(source) })
    },
    forgetDeleted(path) {
      deleted.delete(path)
    },

    plan(writes, known) {
      const order = new PushOrder(writes)
      for (const [path, { version, text }] of deleted) {
        if (renamedTo(text) !== undefined) {
          order.vacate(purge(path, version))
        }
      }

      /** The notes no longer at their path. */
      const gone = new Map<string, SyncedNote>()
      /** Those of them a private note took the path of, while they may live on elsewhere. */
      const taken = new Set<string>()
      for (const write of writes) {
        const { path } = write
        const base = known.get(path)
        const text = base && noteText(base.source)
        if (base === undefined || text === undefined || stays(write, text)) {
          continue
        }
        gone.set(path, base)
        if (renamedTo(text) !== undefined) {
          order.vacate(purge(path, base.version))
        } else if (privateNotes.has(path)) {
          taken.add(path)
        }
      }

      const renames = pairRenames(
        [...gone].map(([path, { source }]) => ({ path, source })),
        writes.flatMap(({ path, source }) =>
          source !== null && (gone.has(path) || !known.has(path)) ? [{ path, source }] : [],
        ),
      )
      for (const [from, to] of renames) {
        const moved = taken.has(from) ? gone.get(from) : undefined
        if (moved !== undefined) {
          // Its versions are not the private note's: they stay.
          order.put({ path: from, source: null, baseVersion: moved.version })
        }
        // Of a row of renames only the last has a free path to go to, or
        // that of a note that is no longer anywhere.
        const emptied = known.has(to) ? to : from
        const base = known.get(emptied)
        if (base !== undefined && !(emptied === to && renames.has(to)) && !order.isLater(to)) {
          order.vacate({ path: emptied, source: null, baseVersion: base.version })
        }
      }
      order.holdBack(renames)
      return order.plan
    },
  }
}

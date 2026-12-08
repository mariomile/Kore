/**
 * What two-way sync with Kore Cloud remembers per vault (Plan 34, slice 3):
 * the change-feed cursor, and for every note the last text both sides agreed
 * on with its Kore Cloud version. That text is the base of the three-way
 * merge when the note changed on both sides, and comparing against it is how
 * an echo of this device's own write is told apart from a real change.
 *
 * Losing the state is safe: the next start reconciles from the whole feed.
 */

/** A note as it was when this device and Kore Cloud last agreed on it. */
export interface SyncedNote {
  version: number
  source: string
  /** The local file's mtime when it last matched `source`; skips rereading it. */
  modifiedMs: number
}

/** A feed cursor plus one remembered record per path: what each sync engine persists. */
export interface CloudPathState<T> {
  cursor(): Promise<number>
  setCursor(seq: number): Promise<void>
  all(): Promise<Map<string, T>>
  set(path: string, value: T): Promise<void>
  delete(path: string): Promise<void>
}

/** The host's persistent store for {@link SyncedNote}s and the notes' cursor. */
export type CloudSyncState = CloudPathState<SyncedNote>

/** An in-memory {@link CloudPathState}, for tests and plain-browser dev. */
export function memoryCloudPathState<T>(): CloudPathState<T> {
  let cursor = 0
  const records = new Map<string, T>()
  return {
    cursor: async () => cursor,
    setCursor: async (seq) => {
      cursor = seq
    },
    all: async () => new Map(records),
    set: async (path, value) => {
      records.set(path, value)
    },
    delete: async (path) => {
      records.delete(path)
    },
  }
}

/** An in-memory {@link CloudSyncState}. */
export function memoryCloudSyncState(): CloudSyncState {
  return memoryCloudPathState<SyncedNote>()
}

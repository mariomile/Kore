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

/** The host's persistent store for {@link SyncedNote}s and the cursor. */
export interface CloudSyncState {
  cursor(): Promise<number>
  setCursor(seq: number): Promise<void>
  all(): Promise<Map<string, SyncedNote>>
  set(path: string, note: SyncedNote): Promise<void>
  delete(path: string): Promise<void>
}

/** An in-memory {@link CloudSyncState}, for tests and plain-browser dev. */
export function memoryCloudSyncState(): CloudSyncState {
  let cursor = 0
  const notes = new Map<string, SyncedNote>()
  return {
    cursor: async () => cursor,
    setCursor: async (seq) => {
      cursor = seq
    },
    all: async () => new Map(notes),
    set: async (path, note) => {
      notes.set(path, note)
    },
    delete: async (path) => {
      notes.delete(path)
    },
  }
}

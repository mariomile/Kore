import {
  vaultRootKey,
  type CloudFileState,
  type CloudPathState,
  type CloudSyncState,
  type KoreCloudAccess,
  type SyncedFile,
  type SyncedNote,
} from '@kore/core'

/**
 * Two-way Kore Cloud sync's memory (cursor, last agreed text per note) in the
 * webview's IndexedDB: one database per Kore Cloud and vault, so another
 * vault or a recreated service starts clean. If the browser ever drops it,
 * the engine reconciles from the whole change feed on the next start.
 * Attachments keep their own store and cursor beside the notes'.
 */

const NOTES = 'notes'
const FILES = 'files'
const META = 'meta'

function databaseName(access: KoreCloudAccess): string {
  // The stable form of the root, so an iOS update moving the sandbox keeps it.
  return `kore.cloud-sync:${access.url}:${vaultRootKey(access.vaultRoot)}`
}

function request<T>(req: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => reject(req.error ?? new Error('IndexedDB request failed'))
  })
}

function open(name: string): Promise<IDBDatabase> {
  const req = indexedDB.open(name, 2)
  req.onupgradeneeded = (event) => {
    if (event.oldVersion < 1) {
      req.result.createObjectStore(NOTES)
      req.result.createObjectStore(META)
    }
    if (event.oldVersion < 2) {
      req.result.createObjectStore(FILES)
    }
  }
  return request(req)
}

function pathState<T>(db: IDBDatabase, entries: string, cursorKey: string): CloudPathState<T> {
  const store = (name: string, mode: IDBTransactionMode) =>
    db.transaction(name, mode).objectStore(name)
  return {
    cursor: async () => ((await request(store(META, 'readonly').get(cursorKey))) as number) ?? 0,
    setCursor: async (seq) => {
      await request(store(META, 'readwrite').put(seq, cursorKey))
    },
    all: async () => {
      const records = store(entries, 'readonly')
      const [keys, values] = await Promise.all([
        request(records.getAllKeys()),
        request(records.getAll() as IDBRequest<T[]>),
      ])
      return new Map(keys.map((key, index) => [String(key), values[index] as T]))
    },
    set: async (path, value) => {
      await request(store(entries, 'readwrite').put(value, path))
    },
    delete: async (path) => {
      await request(store(entries, 'readwrite').delete(path))
    },
  }
}

/** The notes' and the attachments' sync state for `access`'s vault. */
export async function indexedDbCloudSyncState(
  access: KoreCloudAccess,
): Promise<{ notes: CloudSyncState; files: CloudFileState }> {
  const db = await open(databaseName(access))
  return {
    notes: pathState<SyncedNote>(db, NOTES, 'cursor'),
    files: pathState<SyncedFile>(db, FILES, 'fileCursor'),
  }
}

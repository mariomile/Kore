import {
  vaultRootKey,
  type CloudSyncState,
  type KoreCloudAccess,
  type SyncedNote,
} from '@kore/core'

/**
 * Two-way Kore Cloud sync's memory (cursor, last agreed text per note) in the
 * webview's IndexedDB: one database per Kore Cloud and vault, so another
 * vault or a recreated service starts clean. If the browser ever drops it,
 * the engine reconciles from the whole change feed on the next start.
 */

const NOTES = 'notes'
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
  const req = indexedDB.open(name, 1)
  req.onupgradeneeded = () => {
    req.result.createObjectStore(NOTES)
    req.result.createObjectStore(META)
  }
  return request(req)
}

/** The {@link CloudSyncState} for `access`'s vault. */
export async function indexedDbCloudSyncState(access: KoreCloudAccess): Promise<CloudSyncState> {
  const db = await open(databaseName(access))
  const store = (name: string, mode: IDBTransactionMode) =>
    db.transaction(name, mode).objectStore(name)
  return {
    cursor: async () => ((await request(store(META, 'readonly').get('cursor'))) as number) ?? 0,
    setCursor: async (seq) => {
      await request(store(META, 'readwrite').put(seq, 'cursor'))
    },
    all: async () => {
      const notes = store(NOTES, 'readonly')
      const [keys, values] = await Promise.all([
        request(notes.getAllKeys()),
        request(notes.getAll() as IDBRequest<SyncedNote[]>),
      ])
      return new Map(keys.map((key, index) => [String(key), values[index] as SyncedNote]))
    },
    set: async (path, note) => {
      await request(store(NOTES, 'readwrite').put(note, path))
    },
    delete: async (path) => {
      await request(store(NOTES, 'readwrite').delete(path))
    },
  }
}

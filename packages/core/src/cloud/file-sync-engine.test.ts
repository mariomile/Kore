import { describe, expect, it } from 'vitest'
import type {
  CloudFileApi,
  CloudFileChange,
  CloudFilePushResult,
  CloudFileWrite,
  CloudFileWriteResult,
} from './client'
import { fileHash } from './file-rules'
import {
  OFF_RECHECK_MS,
  createFileSync,
  memoryCloudFileState,
  type CloudFileDisk,
} from './file-sync-engine'
import type { CloudSyncStatus } from './path-sync'

const bytes = (text: string) => new TextEncoder().encode(text)
function text(data: Uint8Array | undefined) {
  return data === undefined ? undefined : new TextDecoder().decode(data)
}

/** Kore Cloud's file contract in memory: blobs by hash, compare-and-swap rows, a feed. */
class FakeCloud implements CloudFileApi {
  blobs = new Map<string, Uint8Array<ArrayBuffer>>()
  rows = new Map<string, Omit<CloudFileChange, 'path'>>()
  seq = 0
  on = true
  uploads = 0

  async put(path: string, data: Uint8Array<ArrayBuffer> | null, author: string | null = 'agent') {
    const hash = data === null ? null : await fileHash(data)
    if (hash !== null && data !== null) {
      this.blobs.set(hash, data)
    }
    this.seq += 1
    const version = (this.rows.get(path)?.version ?? 0) + 1
    this.rows.set(path, { hash, size: data?.length ?? 0, version, seq: this.seq, author })
  }

  file(path: string): string | undefined {
    const hash = this.rows.get(path)?.hash
    return hash === null || hash === undefined ? undefined : text(this.blobs.get(hash))
  }

  async fileChanges(since: number, limit = 200) {
    if (!this.on) {
      return null
    }
    const changes = [...this.rows]
      .filter(([, row]) => row.seq > since)
      .sort(([, a], [, b]) => a.seq - b.seq)
      .slice(0, limit)
      .map(([path, row]) => ({ path, ...row }))
    return { changes, cursor: changes.at(-1)?.seq ?? since, more: changes.length === limit }
  }

  async pushFiles(writes: CloudFileWrite[]): Promise<CloudFilePushResult> {
    const results: CloudFileWriteResult[] = []
    for (const write of writes) {
      const current = this.rows.get(write.path)
      const live = current !== undefined && current.hash !== null
      if ((current?.version ?? 0) !== write.baseVersion && !(write.baseVersion === 0 && !live)) {
        results.push({
          path: write.path,
          status: 'conflict',
          version: current?.version ?? 0,
          hash: current?.hash ?? null,
          size: current?.size ?? 0,
        })
        continue
      }
      await this.put(
        write.path,
        write.hash === null ? null : (this.blobs.get(write.hash) ?? null),
        null,
      )
      const row = this.rows.get(write.path)!
      results.push({ path: write.path, status: 'ok', version: row.version, seq: row.seq })
    }
    return { results }
  }

  async uploadBlob(hash: string, data: Uint8Array<ArrayBuffer>) {
    // Like the client: bytes Kore Cloud already holds are not sent again.
    if (!this.blobs.has(hash)) {
      this.uploads += 1
      this.blobs.set(hash, data)
    }
  }

  async downloadBlob(hash: string) {
    return this.blobs.get(hash)!
  }
}

class FakeDisk implements CloudFileDisk {
  files = new Map<string, { data: Uint8Array<ArrayBuffer>; modifiedMs: number }>()
  trash: string[] = []
  clock = 1

  put(path: string, data: string): void {
    this.clock += 1
    this.files.set(path, { data: bytes(data), modifiedMs: this.clock })
  }

  text(path: string): string | undefined {
    return text(this.files.get(path)?.data)
  }

  async list() {
    return [...this.files].map(([path, file]) => ({
      path,
      modifiedMs: file.modifiedMs,
      size: file.data.length,
    }))
  }

  async stat(path: string) {
    const file = this.files.get(path)
    return file === undefined ? null : { modifiedMs: file.modifiedMs, size: file.data.length }
  }

  async spelledOtherwise() {
    return false
  }

  async read(path: string) {
    return this.files.get(path)?.data ?? null
  }

  async write(path: string, data: Uint8Array<ArrayBuffer>) {
    if (this.files.has(path)) {
      this.trash.push(`${path}:${this.text(path)}`)
    }
    this.clock += 1
    this.files.set(path, { data, modifiedMs: this.clock })
  }

  async remove(path: string) {
    this.trash.push(`${path}:${this.text(path)}`)
    this.files.delete(path)
  }
}

function setup(role: 'owner' | 'device' = 'owner') {
  const cloud = new FakeCloud()
  const disk = new FakeDisk()
  let clock = 0
  const statuses: CloudSyncStatus[] = []
  const sync = createFileSync({
    cloud,
    disk,
    state: memoryCloudFileState(),
    role,
    now: () => clock,
    onStatus: (status) => {
      statuses.push(status)
    },
  })
  return { cloud, disk, sync, statuses, advance: (ms: number) => (clock += ms) }
}

describe('file sync', () => {
  it('sends new files once, brings others down, and follows deletions both ways', async () => {
    const { cloud, disk, sync } = setup()
    disk.put('assets/a.pdf', 'pdf A')
    disk.put('assets/copy.pdf', 'pdf A')
    await cloud.put('assets/photo.png', bytes('png'))
    await sync.reconcile()
    expect(cloud.file('assets/a.pdf')).toBe('pdf A')
    // Same bytes at two paths: one blob, sent once.
    expect(cloud.uploads).toBe(1)
    expect(disk.text('assets/photo.png')).toBe('png')

    await cloud.put('assets/photo.png', null)
    disk.files.delete('assets/a.pdf')
    sync.localChanged(['assets/a.pdf'])
    await sync.pull()
    expect(disk.files.has('assets/photo.png')).toBe(false)
    expect(disk.trash).toContain('assets/photo.png:png')
    expect(cloud.rows.get('assets/a.pdf')?.hash).toBeNull()
  })

  it('keeps the change not yet in Kore Cloud, and brings back a file deleted here but changed there', async () => {
    const { cloud, disk, sync } = setup()
    disk.put('assets/a.pdf', 'v1')
    disk.put('assets/b.pdf', 'b1')
    await sync.reconcile()
    await cloud.put('assets/a.pdf', bytes('theirs'))
    disk.put('assets/a.pdf', 'mine')
    await cloud.put('assets/b.pdf', bytes('b2'))
    disk.files.delete('assets/b.pdf')
    sync.localChanged(['assets/a.pdf', 'assets/b.pdf'])
    await sync.pull()
    expect(cloud.file('assets/a.pdf')).toBe('mine')
    expect(disk.text('assets/a.pdf')).toBe('mine')
    expect(disk.text('assets/b.pdf')).toBe('b2')
  })

  it("lets Kore Cloud's file win on a paired device's first sync, trashing the old copy", async () => {
    const { cloud, disk, sync } = setup('device')
    await cloud.put('assets/a.pdf', bytes('fresh'), null)
    disk.put('assets/a.pdf', 'stale copy from GitHub')
    await sync.reconcile()
    expect(disk.text('assets/a.pdf')).toBe('fresh')
    expect(disk.trash).toEqual(['assets/a.pdf:stale copy from GitHub'])
    expect(cloud.file('assets/a.pdf')).toBe('fresh')
  })

  it('stays quiet while Kore Cloud has no files, then catches up once they are on', async () => {
    const { cloud, disk, sync, advance } = setup()
    cloud.on = false
    disk.put('assets/a.pdf', 'pdf')
    await sync.reconcile()
    await sync.pull()
    expect(cloud.uploads).toBe(0)
    cloud.on = true
    advance(OFF_RECHECK_MS)
    await sync.pull()
    expect(cloud.file('assets/a.pdf')).toBe('pdf')
  })

  it('holds an outgoing mass deletion until the yes, even across later flushes', async () => {
    const { cloud, disk, sync, statuses } = setup()
    const paths = Array.from({ length: 30 }, (_, index) => `assets/${index}.pdf`)
    for (const path of paths) {
      disk.put(path, path)
    }
    await sync.reconcile()
    const gone = paths.slice(0, 25)
    for (const path of gone) {
      disk.files.delete(path)
    }
    sync.localChanged(gone)
    await sync.flush()
    expect(statuses.at(-1)).toMatchObject({
      state: 'paused',
      direction: 'outgoing',
      deleted: 25,
      tracked: 30,
    })
    await sync.flush()
    expect(gone.every((path) => cloud.file(path) === path)).toBe(true)

    await sync.confirmDeletions()
    expect(gone.every((path) => cloud.rows.get(path)?.hash === null)).toBe(true)
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
  })

  it('pauses an incoming mass deletion before touching the disk', async () => {
    const { cloud, disk, sync, statuses } = setup()
    const paths = Array.from({ length: 30 }, (_, index) => `assets/${index}.pdf`)
    for (const path of paths) {
      disk.put(path, path)
    }
    await sync.reconcile()
    const gone = paths.slice(0, 25)
    for (const path of gone) {
      await cloud.put(path, null)
    }
    await sync.pull()
    expect(statuses.at(-1)).toMatchObject({ state: 'paused', direction: 'incoming', deleted: 25 })
    expect(disk.files.size).toBe(30)
    expect(disk.trash).toEqual([])

    await sync.confirmDeletions()
    expect(disk.files.size).toBe(5)
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
  })
})

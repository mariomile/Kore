import { beforeEach, describe, expect, it } from 'vitest'
import type {
  CloudChange,
  CloudPushResult,
  CloudSyncApi,
  CloudWrite,
  CloudWriteResult,
} from './client'
import {
  createCloudSync,
  type CloudSync,
  type CloudSyncFiles,
  type CloudSyncStatus,
} from './sync-engine'
import { memoryCloudSyncState } from './sync-state'

/** Kore Cloud's sync contract in memory: compare-and-swap writes and a change feed. */
class FakeCloud implements CloudSyncApi {
  notes = new Map<
    string,
    { source: string | null; version: number; seq: number; author: string | null; why?: string }
  >()
  seq = 0
  pauseDeletionsOver = Infinity

  write(path: string, source: string | null, author: string | null = null): void {
    const version = (this.notes.get(path)?.version ?? 0) + 1
    this.seq += 1
    this.notes.set(path, { source, version, seq: this.seq, author })
  }

  source(path: string): string | null | undefined {
    return this.notes.get(path)?.source
  }

  async changes(since: number, limit = 200) {
    const changes: CloudChange[] = [...this.notes]
      .filter(([, note]) => note.seq > since)
      .sort(([, a], [, b]) => a.seq - b.seq)
      .slice(0, limit)
      .map(([path, note]) => ({ path, ...note }))
    return { changes, cursor: changes.at(-1)?.seq ?? since, more: changes.length === limit }
  }

  async push(writes: CloudWrite[], confirmDeletions = false): Promise<CloudPushResult> {
    const deletions = writes.filter((write) => write.source === null).length
    const hold = !confirmDeletions && deletions > this.pauseDeletionsOver
    const results = writes.map((write): CloudWriteResult => {
      if (hold && write.source === null) {
        return { path: write.path, status: 'rejected', reason: 'massDeletion' }
      }
      const current = this.notes.get(write.path)
      const live = current !== undefined && current.source !== null
      const matches =
        (current?.version ?? 0) === write.baseVersion || (!live && write.baseVersion === 0)
      if (!matches) {
        return {
          path: write.path,
          status: 'conflict',
          version: current?.version ?? 0,
          source: current?.source ?? null,
        }
      }
      if (write.source === null && !live) {
        return { path: write.path, status: 'ok', version: current?.version ?? 0, seq: this.seq }
      }
      this.write(write.path, write.source)
      const stored = this.notes.get(write.path)!
      return { path: write.path, status: 'ok', version: stored.version, seq: stored.seq }
    })
    return hold
      ? { results, paused: { deleted: deletions, tracked: this.notes.size } }
      : { results }
  }
}

class FakeDisk implements CloudSyncFiles {
  notes = new Map<string, { source: string; modifiedMs: number }>()
  clock = 1

  put(path: string, source: string): void {
    this.clock += 1
    this.notes.set(path, { source, modifiedMs: this.clock })
  }

  async list() {
    return [...this.notes].map(([path, note]) => ({ path, modifiedMs: note.modifiedMs }))
  }
  async read(path: string) {
    return this.notes.get(path) ?? null
  }
  async write(path: string, source: string) {
    this.put(path, source)
  }
  /** What `remove` sent to the trash, in order. */
  trashed: string[] = []
  async remove(path: string) {
    const note = this.notes.get(path)
    if (note !== undefined) {
      this.trashed.push(note.source)
    }
    this.notes.delete(path)
  }
}

let cloud: FakeCloud
let disk: FakeDisk
let sync: CloudSync
let statuses: CloudSyncStatus[]
let written: string[]

function start(role: 'owner' | 'device'): CloudSync {
  return createCloudSync({
    cloud,
    files: disk,
    state: memoryCloudSyncState(),
    role,
    onStatus: (status) => {
      statuses.push(status)
    },
    onLocalWrites: (paths) => {
      written.push(...paths)
    },
    now: () => 42,
  })
}

beforeEach(() => {
  cloud = new FakeCloud()
  disk = new FakeDisk()
  statuses = []
  written = []
  sync = start('owner')
})

async function edit(path: string, source: string): Promise<void> {
  disk.put(path, source)
  sync.localChanged([path])
  await sync.flush()
}

describe('cloud sync', () => {
  it('pushes a local edit byte for byte and ignores its own echo on the next pull', async () => {
    const source = '---\ntags: [a]\n---\n# Note\r\n\n  spaced  \n'
    await edit('n.md', source)
    expect(cloud.source('n.md')).toBe(source)
    await sync.pull()
    expect(written).toEqual([])
    expect(statuses.at(-1)).toEqual({ state: 'idle', syncedAt: 42 })
  })

  it('brings an agent edit onto disk', async () => {
    await edit('n.md', '# N\n\none\n')
    cloud.write('n.md', '# N\n\none\n\nfrom Grok\n', 'Grok')
    await sync.pull()
    expect(disk.notes.get('n.md')?.source).toBe('# N\n\none\n\nfrom Grok\n')
    expect(written).toEqual(['n.md'])
  })

  it("announces an agent's write, with its reason, before it reaches disk", async () => {
    const heard: { writes: unknown; onDisk: string | undefined }[] = []
    sync = createCloudSync({
      cloud,
      files: disk,
      state: memoryCloudSyncState(),
      role: 'owner',
      onAgentWrites: async (writes) => {
        heard.push({ writes, onDisk: disk.notes.get('n.md')?.source })
      },
    })
    await edit('n.md', '# N\n')
    cloud.write('n.md', '# N\n\nfrom Claude\n', 'Claude')
    cloud.notes.get('n.md')!.why = 'Logged the call'
    await sync.pull()
    await sync.pull()
    expect(heard).toEqual([
      { writes: [{ agent: 'Claude', path: 'n.md', why: 'Logged the call' }], onDisk: '# N\n' },
    ])
  })

  it('merges a note changed on both sides and sends the merge back', async () => {
    await edit('n.md', '# N\n\nfirst\n\nsecond\n')
    cloud.write('n.md', '# N\n\nfirst from Claude\n\nsecond\n', 'Claude')
    disk.put('n.md', '# N\n\nfirst\n\nsecond on the Mac\n')
    sync.localChanged(['n.md'])
    await sync.flush()
    const merged = '# N\n\nfirst from Claude\n\nsecond on the Mac\n'
    expect(disk.notes.get('n.md')?.source).toBe(merged)
    expect(cloud.source('n.md')).toBe(merged)
  })

  it('deletes an untouched note deleted elsewhere, and keeps one edited here', async () => {
    await edit('a.md', '# A\n')
    await edit('b.md', '# B\n')
    cloud.write('a.md', null)
    cloud.write('b.md', null)
    disk.put('b.md', '# B\n\nstill writing\n')
    sync.localChanged(['b.md'])
    await sync.pull()
    expect(disk.notes.has('a.md')).toBe(false)
    expect(disk.notes.get('b.md')?.source).toBe('# B\n\nstill writing\n')
    expect(cloud.source('b.md')).toBe('# B\n\nstill writing\n')
  })

  it('deletes in Kore Cloud what is deleted here, and a note made private', async () => {
    await edit('a.md', '# A\n')
    await edit('p.md', '# P\n')
    disk.notes.delete('a.md')
    sync.localChanged(['a.md'])
    await edit('p.md', '---\nprivate: true\n---\n# P\n')
    expect(cloud.source('a.md')).toBeNull()
    expect(cloud.source('p.md')).toBeNull()
    await edit('secret.md', '---\nprivate: true\n---\nnever\n')
    expect(cloud.notes.has('secret.md')).toBe(false)
  })

  it('pauses before an incoming mass deletion until the user says yes', async () => {
    for (let n = 0; n < 30; n += 1) {
      disk.put(`${n}.md`, `# ${n}\n`)
      sync.localChanged([`${n}.md`])
    }
    await sync.flush()
    for (let n = 0; n < 25; n += 1) {
      cloud.write(`${n}.md`, null)
    }
    await sync.pull()
    expect(statuses.at(-1)).toEqual({
      state: 'paused',
      direction: 'incoming',
      deleted: 25,
      tracked: 30,
      paths: Array.from({ length: 25 }, (_, n) => `${n}.md`),
    })
    expect(disk.notes.size).toBe(30)
    await sync.confirmDeletions()
    expect(disk.notes.size).toBe(5)
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
  })

  it('reports an outgoing deletion Kore Cloud holds back, and sends it after the yes', async () => {
    await edit('a.md', '# A\n')
    await edit('b.md', '# B\n')
    cloud.pauseDeletionsOver = 1
    disk.notes.clear()
    sync.localChanged(['a.md', 'b.md'])
    await sync.flush()
    expect(statuses.at(-1)).toMatchObject({
      state: 'paused',
      direction: 'outgoing',
      deleted: 2,
      paths: ['a.md', 'b.md'],
    })
    expect(cloud.source('a.md')).toBe('# A\n')
    await sync.confirmDeletions()
    expect(cloud.source('a.md')).toBeNull()
  })

  it('holds a mass deletion as one set instead of sending it batch by batch', async () => {
    for (let n = 0; n < 400; n += 1) {
      disk.put(`${n}.md`, `# ${n}\n`)
      sync.localChanged([`${n}.md`])
    }
    await sync.flush()
    for (let n = 0; n < 120; n += 1) {
      disk.notes.delete(`${n}.md`)
      sync.localChanged([`${n}.md`])
    }
    await edit('kept.md', '# Kept\n')
    expect(statuses.at(-1)).toEqual({
      state: 'paused',
      direction: 'outgoing',
      deleted: 120,
      tracked: 400,
      paths: Array.from({ length: 120 }, (_, n) => `${n}.md`),
    })
    expect([...cloud.notes.values()].filter((note) => note.source === null)).toHaveLength(0)
    expect(cloud.source('kept.md')).toBe('# Kept\n')
    await sync.confirmDeletions()
    expect(cloud.source('0.md')).toBeNull()
    expect(cloud.source('119.md')).toBeNull()
  })

  it('keeps held deletions here when Kore Cloud would take them later', async () => {
    await edit('a.md', '# A\n')
    await edit('b.md', '# B\n')
    cloud.pauseDeletionsOver = 1
    disk.notes.clear()
    sync.localChanged(['a.md', 'b.md'])
    await sync.flush()
    // The server's window has passed: it would take them now.
    cloud.pauseDeletionsOver = Infinity
    await sync.pull()
    await sync.reconcile()
    expect(cloud.source('a.md')).toBe('# A\n')
    expect(statuses.at(-1)).toMatchObject({ state: 'paused', direction: 'outgoing', deleted: 2 })
    await sync.confirmDeletions()
    expect(cloud.source('a.md')).toBeNull()
    expect(cloud.source('b.md')).toBeNull()
  })

  it('on the first sync keeps this Mac’s text over its own older upload, and merges an agent’s', async () => {
    cloud.write('mine.md', '# Mine\n\nold\n')
    cloud.write('agent.md', '# Agent\n\none\n', 'Grok')
    disk.put('mine.md', '# Mine\n\nnew\n')
    disk.put('agent.md', '# Agent\n\none\n\ntwo\n')
    disk.put('only-here.md', '# Only here\n')
    await sync.reconcile()
    expect(cloud.source('mine.md')).toBe('# Mine\n\nnew\n')
    expect(disk.notes.get('mine.md')?.source).toBe('# Mine\n\nnew\n')
    expect(cloud.source('agent.md')).toContain('one')
    expect(disk.notes.get('agent.md')?.source).toContain('two')
    expect(cloud.source('only-here.md')).toBe('# Only here\n')
  })

  it('catches edits and deletions made while Kore was closed', async () => {
    await edit('a.md', '# A\n')
    await edit('b.md', '# B\n')
    disk.put('a.md', '# A\n\noffline\n')
    disk.notes.delete('b.md')
    await sync.reconcile()
    expect(cloud.source('a.md')).toBe('# A\n\noffline\n')
    expect(cloud.source('b.md')).toBeNull()
  })

  it('reports offline when Kore Cloud is unreachable and recovers on the next run', async () => {
    const push = cloud.push.bind(cloud)
    cloud.push = async () => {
      throw new Error('network down')
    }
    disk.put('n.md', '# N\n')
    sync.localChanged(['n.md'])
    await sync.flush()
    expect(statuses.at(-1)).toEqual({ state: 'offline', message: 'network down' })
    cloud.push = push
    await sync.flush()
    expect(cloud.source('n.md')).toBe('# N\n')
  })

  it('on a device joining, keeps Kore Cloud’s text and trashes its own older copy', async () => {
    sync = start('device')
    cloud.write('notes/a.md', '# A\n\nnewer on the Mac\n')
    cloud.write('notes/gone.md', '# Gone\n')
    cloud.write('notes/gone.md', null)
    disk.put('notes/a.md', '# A\n\nolder on the phone\n')
    disk.put('notes/gone.md', '# Gone\n')
    disk.put('notes/phone-only.md', '# Phone\n')
    await sync.reconcile()
    expect(disk.notes.get('notes/a.md')?.source).toBe('# A\n\nnewer on the Mac\n')
    expect(disk.notes.has('notes/gone.md')).toBe(false)
    expect(disk.trashed).toEqual(['# A\n\nolder on the phone\n', '# Gone\n'])
    expect(cloud.source('notes/a.md')).toBe('# A\n\nnewer on the Mac\n')
    expect(cloud.source('notes/gone.md')).toBeNull()
    expect(cloud.source('notes/phone-only.md')).toBe('# Phone\n')
  })
})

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

/** One clock for Kore Cloud's store times and the disk's mtimes, so "newer" means something. */
let tick = 0

/** Kore Cloud's sync contract in memory: compare-and-swap writes and a change feed. */
class FakeCloud implements CloudSyncApi {
  notes = new Map<
    string,
    {
      source: string | null
      version: number
      seq: number
      author: string | null
      why?: string
      movedTo?: string
      updatedAt: string
    }
  >()
  seq = 0
  pauseDeletionsOver = Infinity
  /** Every push's writes, in order. */
  pushed: CloudWrite[] = []
  /** Every push's writes, one array per push. */
  pushes: CloudWrite[][] = []

  write(path: string, source: string | null, author: string | null = null, movedTo?: string): void {
    const version = (this.notes.get(path)?.version ?? 0) + 1
    this.seq += 1
    tick += 1
    const updatedAt = new Date(tick).toISOString()
    this.notes.set(path, {
      source,
      version,
      seq: this.seq,
      author,
      updatedAt,
      ...(movedTo === undefined ? {} : { movedTo }),
    })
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
    this.pushed.push(...writes)
    this.pushes.push(writes)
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
  /** Paths iCloud evicted: listed by name only, unreadable. */
  evicted = new Set<string>()

  put(path: string, source: string): void {
    tick += 1
    this.notes.set(path, { source, modifiedMs: tick })
  }

  async list() {
    return [
      ...[...this.notes].map(([path, note]) => ({ path, modifiedMs: note.modifiedMs })),
      ...[...this.evicted].map((path) => ({ path, modifiedMs: 1, placeholder: true })),
    ]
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
  tick = 1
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

  it('sends a restore with its reason once, so Kore Cloud keeps the text it replaces', async () => {
    const reasons = new Map<string, string>()
    sync = createCloudSync({
      cloud,
      files: disk,
      state: memoryCloudSyncState(),
      role: 'owner',
      reasons,
    })
    await edit('n.md', '# N\n\nnow\n')
    reasons.set('n.md', 'Restored the version of 2026-12-13T10:00:00Z')
    await edit('n.md', '# N\n\nthen\n')
    await edit('n.md', '# N\n\nlater\n')
    expect(cloud.pushed.map((write) => write.why)).toEqual([
      undefined,
      'Restored the version of 2026-12-13T10:00:00Z',
      undefined,
    ])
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

  it('moves a folder of 150 notes without pausing, each move in one push', async () => {
    for (let n = 0; n < 150; n += 1) {
      disk.put(`Old/${n}.md`, `# ${n}\n`)
      sync.localChanged([`Old/${n}.md`])
    }
    await sync.flush()
    cloud.pushes = []
    for (let n = 0; n < 150; n += 1) {
      disk.notes.delete(`Old/${n}.md`)
      disk.put(`New/${n}.md`, `# ${n}\n`)
      sync.localChanged([`Old/${n}.md`, `New/${n}.md`])
    }
    await sync.flush()
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
    expect(cloud.source('Old/7.md')).toBeNull()
    expect(cloud.source('New/7.md')).toBe('# 7\n')
    for (const push of cloud.pushes) {
      const paths = new Set(push.map((write) => write.path))
      for (const write of push) {
        if (write.source === null) {
          expect(paths.has(write.path.replace('Old/', 'New/'))).toBe(true)
        }
      }
    }
  })

  it('takes a folder moved elsewhere without pausing', async () => {
    for (let n = 0; n < 150; n += 1) {
      disk.put(`Old/${n}.md`, `# ${n}\n`)
      sync.localChanged([`Old/${n}.md`])
    }
    await sync.flush()
    for (let n = 0; n < 150; n += 1) {
      cloud.write(`New/${n}.md`, `# ${n}\n`)
      cloud.write(`Old/${n}.md`, null, null, `New/${n}.md`)
    }
    await sync.pull()
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
    expect(disk.notes.has('Old/7.md')).toBe(false)
    expect(disk.notes.get('New/7.md')?.source).toBe('# 7\n')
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
  it('on a Mac that lost its sync memory, keeps a newer edit from elsewhere and trashes its own copy', async () => {
    disk.put('n.md', '# N\n\nolder on this Mac\n')
    cloud.write('n.md', '# N\n\nnewer from the phone\n')
    await sync.reconcile()
    expect(disk.notes.get('n.md')?.source).toBe('# N\n\nnewer from the phone\n')
    expect(cloud.source('n.md')).toBe('# N\n\nnewer from the phone\n')
    expect(disk.trashed).toEqual(['# N\n\nolder on this Mac\n'])
  })

  it('never takes a note iCloud evicted for a deletion', async () => {
    await edit('a.md', '# A\n')
    await edit('b.md', '# B\n')
    disk.notes.delete('a.md')
    disk.evicted.add('a.md')
    await sync.reconcile()
    await sync.flush()
    expect(cloud.source('a.md')).toBe('# A\n')
    expect(cloud.pushed.filter((write) => write.source === null)).toEqual([])
    // Deleted for real: the watcher reports the path itself.
    disk.evicted.delete('a.md')
    sync.localChanged(['a.md'])
    await sync.flush()
    expect(cloud.source('a.md')).toBeNull()
  })

  it('pauses before an incoming wipe split over many pages of the feed', async () => {
    for (let n = 0; n < 1000; n += 1) {
      disk.put(`${n}.md`, `# ${n}\n`)
      sync.localChanged([`${n}.md`])
    }
    await sync.flush()
    // 50 deletions, 10 on each page of 200: no single page reaches the guard.
    for (let n = 0; n < 1000; n += 1) {
      cloud.write(`${n}.md`, n % 20 === 0 ? null : `# ${n}\n\nedited\n`, 'Grok')
    }
    await sync.pull()
    expect(statuses.at(-1)).toMatchObject({ state: 'paused', direction: 'incoming' })
    // Not one deletion lands before the yes, however many pages came first,
    // and a later pull pauses again rather than letting the rest through.
    expect(disk.notes.size).toBe(1000)
    await sync.pull()
    expect(statuses.at(-1)).toMatchObject({ state: 'paused', direction: 'incoming' })
    expect(disk.notes.size).toBe(1000)
    await sync.confirmDeletions()
    expect(disk.notes.size).toBe(1000 - 50)
    expect(disk.notes.get('1.md')?.source).toBe('# 1\n\nedited\n')
  })

  it('lets a few deletions through even when the pull runs over many pages', async () => {
    for (let n = 0; n < 500; n += 1) {
      disk.put(`${n}.md`, `# ${n}\n`)
      sync.localChanged([`${n}.md`])
    }
    await sync.flush()
    for (let n = 0; n < 500; n += 1) {
      cloud.write(`${n}.md`, n % 50 === 0 ? null : `# ${n}\n\nedited\n`, 'Grok')
    }
    await sync.pull()
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
    expect(disk.notes.size).toBe(500 - 10)
  })

  it('takes a note made private out of Kore Cloud with its history, and never writes over it', async () => {
    await edit('p.md', '# P\n\none\n')
    cloud.write('p.md', '# P\n\none\n\nfrom Claude\n', 'Claude')
    const secret = '---\nprivate: true\n---\n# P\n\none\n\nmy secret\n'
    await edit('p.md', secret)
    expect(cloud.source('p.md')).toBeNull()
    expect(cloud.pushed.at(-1)).toMatchObject({ path: 'p.md', source: null, purge: true })
    const onDisk = disk.notes.get('p.md')?.source ?? ''
    expect(onDisk).toContain('private: true')
    expect(onDisk).toContain('my secret')
    expect(onDisk).toContain('from Claude')
  })

  describe('a note made private and renamed before the next sync', () => {
    const SECRET = '---\nprivate: true\n---\n# Home\n\nplan the move\n\nand more\n'

    beforeEach(async () => {
      await edit('work/plan.md', '# Plan\n\nplan the move\n')
      disk.notes.delete('work/plan.md')
      disk.put('home/new.md', SECRET)
    })

    it.each([
      ['in one go', [['work/plan.md', 'home/new.md']]],
      ['the old name first', [['work/plan.md'], ['home/new.md']]],
      ['the new name first', [['home/new.md'], ['work/plan.md']]],
    ])('leaves Kore Cloud with its history: %s', async (_, reports) => {
      for (const paths of reports) {
        sync.localChanged(paths)
        await sync.flush()
      }
      expect(cloud.source('work/plan.md')).toBeNull()
      expect(cloud.pushed.at(-1)).toMatchObject({ path: 'work/plan.md', source: null, purge: true })
      expect(cloud.pushed.some(({ path }) => path === 'home/new.md')).toBe(false)
      const sent = cloud.pushed.length
      await sync.reconcile()
      expect(cloud.pushed).toHaveLength(sent)
    })

    it('leaves it when the app was closed meanwhile', async () => {
      await sync.reconcile()
      expect(cloud.pushed.at(-1)).toMatchObject({ path: 'work/plan.md', purge: true })
    })

    it('leaves alone a note that took the old name before the new one was seen', async () => {
      sync.localChanged(['work/plan.md'])
      await sync.flush()
      cloud.write('work/plan.md', '# Plan\n\nanother one\n', 'Grok')
      sync.localChanged(['home/new.md'])
      await sync.flush()
      expect(cloud.source('work/plan.md')).toContain('another one')
      expect(disk.notes.get('home/new.md')?.source).toBe(SECRET)
      await sync.pull()
      expect(disk.notes.get('work/plan.md')?.source).toContain('another one')
    })

    it('takes what was written there meanwhile along', async () => {
      cloud.write('work/plan.md', '# Plan\n\nplan the move\n\nfrom Grok\n', 'Grok')
      sync.localChanged(['work/plan.md', 'home/new.md'])
      await sync.flush()
      expect(cloud.source('work/plan.md')).toBeNull()
      const kept = disk.notes.get('home/new.md')?.source ?? ''
      expect(kept).toContain('private: true')
      expect(kept).toContain('and more')
      expect(kept).toContain('from Grok')
    })
  })

  it('takes a note out that is private and too large to share', async () => {
    await edit('p.md', '# P\n\none\n')
    await edit('p.md', `---\nprivate: true\n---\n# P\n\n${'one more line\n'.repeat(80_000)}`)
    expect(cloud.source('p.md')).toBeNull()
    expect(cloud.pushed.at(-1)).toMatchObject({ path: 'p.md', purge: true })
  })

  describe('a deleted note and a private one', () => {
    const LINES = [
      'The bank wants the papers by the end of May.',
      '- [ ] Call Vera about the second loan',
      'We can sell the car if the price goes up.',
    ]

    async function purges(gone: string, secret: string): Promise<boolean> {
      await edit('gone.md', gone)
      disk.notes.delete('gone.md')
      disk.put('secret.md', `---\nprivate: true\n---\n${secret}`)
      sync.localChanged(['gone.md', 'secret.md'])
      await sync.flush()
      expect(cloud.source('gone.md')).toBeNull()
      return cloud.pushed.some(({ path, purge }) => path === 'gone.md' && purge === true)
    }

    it.each([
      ['a line edited', LINES.join('\n'), `${LINES[0]}\n${LINES[1]}\nThe car stays with us.`],
      ['a task ticked', LINES.join('\n'), LINES.join('\n').replace('[ ]', '[x]')],
      [
        'links to a folder renamed with it',
        '- [[Old/Budget]]\n- [[Old/People|Us]]\n',
        '- [[New/Budget]]\n- [[New/People|Us]]\n',
      ],
      ['no more than a few words', '# Bank\n\npin 1234', '# Bank\n\npin 1234'],
    ])('are one, with %s', async (_, gone, secret) => {
      expect(await purges(gone, secret)).toBe(true)
    })

    it.each([
      [
        'headings of one template',
        '# A\n\n## Notes\n\n## Actions\n',
        `# B\n\n## Notes\n\n${LINES[0]}\n\n## Actions\n`,
      ],
      [
        'empty tasks and labels',
        '## Notes\n- [ ]\n- [ ]\nAttendees:\n---\n',
        `## Notes\n- [ ]\nAttendees:\n---\n${LINES[0]}\n`,
      ],
      [
        'questions of one template',
        'What went well today?\nWhat would I do again tomorrow?\nThe garden.\n',
        'What went well today?\nWhat would I do again tomorrow?\nThe loan.\n',
      ],
      ['one line of three', LINES.join('\n'), `${LINES[0]}\n`],
      ['a short line', '# Monday\n\ncall mum\n', '# Friday\n\ncall mum\n'],
      [
        'a quote in a longer note',
        LINES[0]!,
        `${LINES.join('\n')}\nAnd a lot more was said about all of this.\n`,
      ],
    ])('are two, with %s in common', async (_, gone, secret) => {
      expect(await purges(gone, secret)).toBe(false)
    })
  })

  it('takes many notes made private out without asking', async () => {
    const paths = Array.from({ length: 30 }, (_, n) => `${n}.md`)
    for (const path of paths) {
      disk.put(path, `# ${path}\n`)
    }
    await sync.reconcile()
    for (const path of paths) {
      disk.put(path, `---\nprivate: true\n---\n# ${path}\n`)
    }
    sync.localChanged(paths)
    await sync.flush()
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
    expect(paths.map((path) => cloud.source(path))).toEqual(paths.map(() => null))
  })

  it('sends each note renamed in one push with its old name, and never holds it', async () => {
    const text = (n: number): string => `# ${n}\n\nThe words that only note number ${n} has.\n`
    const numbers = Array.from({ length: 30 }, (_, n) => n)
    for (const n of numbers) {
      disk.put(`old ${n}.md`, text(n))
    }
    await sync.reconcile()
    cloud.pushes = []
    for (const n of numbers) {
      disk.notes.delete(`old ${n}.md`)
      disk.put(`new ${n}.md`, text(n))
    }
    await sync.reconcile()
    expect(statuses.at(-1)).toMatchObject({ state: 'idle' })
    for (const push of cloud.pushes) {
      const paths = push.map(({ path }) => path)
      expect(paths.filter((path) => path.startsWith('old')).toSorted()).toEqual(
        paths
          .flatMap((path) => (path.startsWith('new') ? path.replace('new', 'old') : []))
          .toSorted(),
      )
    }
  })

  it('keeps a new note at the path of a renamed one that someone changed meanwhile', async () => {
    const plan = '# Plan\n\nThe house in Turin costs less than we thought.\n'
    await edit('plan.md', plan)
    cloud.write('plan.md', `${plan}\nfrom Grok\n`, 'Grok')
    disk.put('trip.md', plan)
    disk.put('plan.md', '# Cake\n\nA cup of flour, two eggs and a spoon of sugar.\n')
    sync.localChanged(['plan.md', 'trip.md'])
    await sync.flush()
    for (const source of [disk.notes.get('plan.md')?.source, cloud.source('plan.md')]) {
      expect(source).toContain('two eggs')
      expect(source).toContain('from Grok')
    }
  })

  it('keeps the history of a deleted note that no private note holds whole', async () => {
    await edit('a.md', '# A\n\nshared line\n\nonly here\n')
    await edit('empty.md', '# Empty\n')
    disk.put('secret.md', '---\nprivate: true\n---\n# S\n\nshared line\n')
    disk.notes.delete('a.md')
    disk.notes.delete('empty.md')
    sync.localChanged(['a.md', 'empty.md', 'secret.md'])
    await sync.flush()
    expect(cloud.source('a.md')).toBeNull()
    expect(cloud.pushed.some(({ purge }) => purge === true)).toBe(false)
  })

  it('keeps both texts in the note when one carries conflict markers it cannot merge', async () => {
    await edit('n.md', '# N\n\nbase\n')
    cloud.write('n.md', '# N\n\n<<<<<<< ours\na\n=======\nb\n>>>>>>> theirs\n', 'Grok')
    disk.put('n.md', '# N\n\nmine\n')
    sync.localChanged(['n.md'])
    await sync.flush()
    const kept = disk.notes.get('n.md')?.source ?? ''
    expect(kept).toContain('mine')
    expect(kept).toContain('=======')
    expect(cloud.source('n.md')).toBe(kept)
  })

  it('takes an edit from elsewhere into a private note without ever sending it up', async () => {
    await edit('p.md', '# P\n\none\n')
    disk.put('p.md', '---\nprivate: true\n---\n# P\n\none\n\nsecret\n')
    cloud.write('p.md', '# P\n\none\n\nfrom Grok\n', 'Grok')
    await sync.pull()
    const onDisk = disk.notes.get('p.md')?.source ?? ''
    expect(onDisk).toContain('private: true')
    expect(onDisk).toContain('secret')
    expect(onDisk).toContain('from Grok')
    expect(cloud.source('p.md')).toBeNull()
    expect(cloud.pushed.some((write) => write.source?.includes('secret') === true)).toBe(false)
  })

  it('leaves alone a note from elsewhere at the path of a private note never shared', async () => {
    const secret = '---\nprivate: true\n---\n# P\n\nsecret\n'
    disk.put('p.md', secret)
    cloud.write('p.md', '# P\n\nfrom the iPhone\n')
    await sync.pull()
    await sync.flush()
    expect(disk.notes.get('p.md')?.source).toBe(secret)
    expect(cloud.source('p.md')).toBe('# P\n\nfrom the iPhone\n')
    expect(cloud.pushed.some((write) => write.path === 'p.md')).toBe(false)
  })

  it('keeps a private note never shared when Kore Cloud deletes a note at its path', async () => {
    const secret = '---\nprivate: true\n---\n# P\n\nsecret\n'
    cloud.write('p.md', '# P\n')
    cloud.write('p.md', null)
    disk.put('p.md', secret)
    sync = start('device')
    await sync.reconcile()
    expect(disk.notes.get('p.md')?.source).toBe(secret)
  })

  it('pauses a joining device before Kore Cloud’s deletions take its own notes', async () => {
    for (let n = 0; n < 150; n += 1) {
      cloud.write(`${n}.md`, `# ${n}\n`)
      cloud.write(`${n}.md`, null)
      disk.put(`${n}.md`, `# ${n}\n`)
    }
    sync = start('device')
    await sync.reconcile()
    expect(statuses.at(-1)).toMatchObject({ state: 'paused', direction: 'incoming' })
    expect(disk.notes.size).toBe(150)
    expect(cloud.pushed).toEqual([])
  })

  it('carries out a yes only in the direction the user saw', async () => {
    for (let n = 0; n < 30; n += 1) {
      disk.put(`${n}.md`, `# ${n}\n`)
      sync.localChanged([`${n}.md`])
    }
    await sync.flush()
    cloud.pauseDeletionsOver = 1
    disk.notes.delete('0.md')
    disk.notes.delete('1.md')
    sync.localChanged(['0.md', '1.md'])
    await sync.flush()
    expect(statuses.at(-1)).toMatchObject({ state: 'paused', direction: 'outgoing' })
    // Meanwhile a wipe arrives from elsewhere: the yes to the outgoing pause must not let it in.
    for (let n = 2; n < 30; n += 1) {
      cloud.write(`${n}.md`, null)
    }
    await sync.confirmDeletions()
    expect(cloud.source('0.md')).toBeNull()
    expect(disk.notes.size).toBe(28)
    expect(statuses.at(-1)).toMatchObject({ state: 'paused', direction: 'incoming' })
  })
})

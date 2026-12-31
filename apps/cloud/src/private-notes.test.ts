import {
  type CloudChangePage,
  type CloudPushResult,
  type CloudSync,
  type CloudSyncApi,
  type CloudWrite,
  createCloudSync,
  memoryCloudSyncState,
} from '@kore/core/cloud'
import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { handleSync } from './sync'

/** The devices' own sync against this Worker's: what a private note leaves in Kore Cloud. */

const PRIVATE = '---\nprivate: true\n---\n'
const PLAN =
  '# Plan\n\nThe house in Turin costs less than we thought.\n\nAsk Vera about the loan.\n'
const LETTER = '# Letter\n\nDear Ada, the train leaves at nine on Friday.\n'
const RECIPE = '# Untitled\n\nA cup of flour, two eggs and a spoon of sugar.\n'

let d1: ReturnType<typeof fakeD1>
let store: NoteStore

beforeEach(async () => {
  d1 = fakeD1()
  store = new NoteStore(d1.binding)
  await store.ensureSchema()
})

function api(device: string): CloudSyncApi {
  const ask = async <Answer>(path: string, body?: unknown): Promise<Answer> => {
    const init = body === undefined ? {} : { method: 'POST', body: JSON.stringify(body) }
    const request = new Request(`https://kore.example/sync/${path}`, init)
    const response = await handleSync(request, store, device)
    expect(response.status).toBe(200)
    return (await response.json()) as Answer
  }
  return {
    changes: async (since, limit = 200) =>
      await ask<CloudChangePage>(`changes?since=${since}&limit=${limit}`),
    push: async (writes: CloudWrite[], confirmDeletions = false) =>
      await ask<CloudPushResult>('push', { writes, confirmDeletions }),
  }
}

/** A device with its notes and what it remembers; its app can restart. */
class Device {
  readonly notes = new Map<string, { source: string; modifiedMs: number }>()
  readonly #name: string
  readonly #state = memoryCloudSyncState()
  #sync: CloudSync
  #tick = 0

  constructor(name: string) {
    this.#name = name
    this.#sync = this.#start()
  }

  #start(): CloudSync {
    return createCloudSync({
      cloud: api(this.#name),
      files: {
        list: async () => [...this.notes].map(([path, { modifiedMs }]) => ({ path, modifiedMs })),
        read: async (path) => this.notes.get(path) ?? null,
        write: async (path, source) => {
          this.#put(path, source)
        },
        remove: async (path) => {
          this.notes.delete(path)
        },
      },
      state: this.#state,
      role: 'device',
    })
  }

  #put(path: string, source: string): void {
    this.#tick += 1
    this.notes.set(path, { source, modifiedMs: this.#tick })
  }

  restart(): void {
    this.#sync.stop()
    this.#sync = this.#start()
  }

  /** Changes files at once, null removes one, as the watcher reports them. */
  change(files: Readonly<Record<string, string | null>>): void {
    for (const [path, source] of Object.entries(files)) {
      if (source === null) {
        this.notes.delete(path)
      } else {
        this.#put(path, source)
      }
    }
    this.#sync.localChanged(Object.keys(files))
  }

  async sync(): Promise<void> {
    await this.#sync.pull()
  }

  async save(files: Readonly<Record<string, string | null>>): Promise<void> {
    this.change(files)
    await this.#sync.flush()
  }
}

/** Every text Kore Cloud still has of any note, now or kept. */
function textsKept(): string[] {
  const rows = d1.sqlite
    .prepare(
      `SELECT source FROM notes WHERE deleted = 0 UNION ALL SELECT source FROM note_versions`,
    )
    .all() as { source: string }[]
  return rows.map(({ source }) => source)
}

describe('a private note', () => {
  it('leaves nothing at a name it had while it was public, after a restart', async () => {
    const mac = new Device('mac')
    await mac.save({ 'plan.md': PLAN })
    await mac.save({ 'plan.md': null, 'trip.md': PLAN.replace('# Plan', '# Trip') })
    expect(await store.history.trash(5)).toEqual([])
    mac.restart()
    await mac.save({ 'trip.md': `${PRIVATE}${PLAN}` })
    expect(textsKept()).toEqual([])
  })

  it('leaves nothing at a name it had when another device makes it private', async () => {
    const mac = new Device('mac')
    const phone = new Device('phone')
    await mac.save({ 'plan.md': PLAN })
    await mac.save({ 'plan.md': null, 'trip.md': PLAN })
    await phone.sync()
    await phone.save({ 'trip.md': `${PRIVATE}${PLAN}` })
    expect(textsKept()).toEqual([])
  })

  it('takes nothing of another note that only had its file name', async () => {
    const mac = new Device('mac')
    await mac.save({ 'a/Untitled.md': RECIPE })
    await mac.save({ 'a/Untitled.md': null, 'b/Untitled.md': PLAN })
    await mac.save({ 'b/Untitled.md': `${PRIVATE}${PLAN}` })
    expect(textsKept()).toEqual([RECIPE])
    expect(await store.history.trash(5)).toMatchObject([{ path: 'a/Untitled.md' }])
  })

  it('takes nothing of another note whose name it took', async () => {
    const mac = new Device('mac')
    await mac.save({ 'plan.md': PLAN, 'home.md': RECIPE })
    await mac.save({ 'plan.md': `${PRIVATE}${RECIPE}`, 'home.md': null, 'trip.md': PLAN })
    expect(new Set(textsKept())).toEqual(new Set([PLAN]))
    expect(await store.history.of('plan.md', 5)).toHaveLength(1)
  })

  it('leaves nothing when it is one of very many made private at once', async () => {
    const mac = new Device('mac')
    const paths = Array.from({ length: 45 }, (_, index) => `diary/${index}.md`)
    mac.change(Object.fromEntries(paths.map((path) => [path, `${PLAN}\n${path}\n`])))
    await mac.save({ 'keep.md': RECIPE, 'gone.md': RECIPE })
    await mac.save(Object.fromEntries(paths.map((path) => [path, `${PRIVATE}${PLAN}\n${path}\n`])))
    expect(textsKept()).toEqual([RECIPE, RECIPE])
    // Nor do they count against a deletion that follows.
    await mac.save({ 'gone.md': null })
    expect(await store.get('gone.md')).toBeNull()
  })

  it('leaves nothing where another note took its old name while it was public', async () => {
    const mac = new Device('mac')
    await mac.save({ 'plan.md': PLAN })
    await mac.save({ 'plan.md': RECIPE, 'trip.md': PLAN })
    mac.restart()
    await mac.save({ 'trip.md': `${PRIVATE}${PLAN}` })
    expect(textsKept()).toEqual([RECIPE])
  })

  it('leaves nothing where notes took the names of each other', async () => {
    const mac = new Device('mac')
    await mac.save({ '1.md': PLAN, '2.md': RECIPE, '3.md': LETTER })
    await mac.save({ '1.md': null, '2.md': PLAN, '3.md': RECIPE, '4.md': LETTER })
    mac.restart()
    await mac.save({ '2.md': `${PRIVATE}${PLAN}` })
    expect(new Set(textsKept())).toEqual(new Set([RECIPE, LETTER]))
    await mac.save({ '3.md': `${PRIVATE}${RECIPE}` })
    expect(new Set(textsKept())).toEqual(new Set([LETTER]))
  })

  it('leaves nothing after it took the name of a note deleted at once', async () => {
    const mac = new Device('mac')
    await mac.save({ 'plan.md': PLAN, 'home.md': RECIPE })
    await mac.save({ 'plan.md': null, 'home.md': PLAN })
    mac.restart()
    await mac.save({ 'home.md': null, 'trip.md': `${PRIVATE}${PLAN}` })
    expect(textsKept()).not.toContain(PLAN)
  })

  it('leaves nothing where another note took its old name at once', async () => {
    const mac = new Device('mac')
    await mac.save({ 'plan.md': PLAN })
    await mac.save({ 'plan.md': RECIPE, 'home.md': `${PRIVATE}${PLAN}` })
    expect(textsKept()).toEqual([RECIPE])
  })
})

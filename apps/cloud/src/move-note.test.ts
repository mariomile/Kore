import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { MAX_LINK_REWRITES } from './move-note'
import { NoteStore, type WriteOutcome, type WritePrecondition, type WriteRequest } from './store'
import { callTool } from './tools'

let store: NoteStore

beforeEach(async () => {
  store = new NoteStore(fakeD1().binding)
  await store.ensureSchema()
})

const grok = { agent: 'Grok', canWrite: true }

async function move(from: unknown, to: unknown, on: NoteStore = store) {
  const result = await callTool(on, 'move_note', { from, to }, grok)
  const text = result.content[0]?.text ?? ''
  return { error: result.isError === true, text, value: result.isError ? null : JSON.parse(text) }
}

async function seed(notes: Record<string, string>, on: NoteStore = store): Promise<void> {
  await on.writeMany(
    Object.entries(notes).map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
}

/** A store where another writer edits `path` just before the move's guarded batch runs. */
class RacedStore extends NoteStore {
  path = ''

  override async writeManyIf(
    preconditions: readonly WritePrecondition[],
    requests: readonly WriteRequest[],
  ): Promise<WriteOutcome[] | null> {
    // Only the move's guarded batch: the edit below goes through writeMany too.
    const current = preconditions.length > 0 ? await this.get(this.path) : null
    if (current !== null) {
      await this.write({
        path: this.path,
        source: `${current.source}\nedited meanwhile\n`,
        baseVersion: current.version,
      })
    }
    return await super.writeManyIf(preconditions, requests)
  }
}

describe('move_note', () => {
  it('moves a note and retargets the path links other notes hold to it', async () => {
    await seed({
      '_inbox/plan.md': '# Plan\n\nShip it.\n',
      'a.md': '# A\n\nsee [[_inbox/plan]] and [[_inbox/plan|the plan]]\n',
      'b.md': '# B\n\nby title: [[Plan]]\n',
      'c.md': '# C\n\nspelled [[_Inbox/Plan.md#Goals]]\n',
      // Found by the search, read, and left alone: a mention, not a link.
      'd.md': '# D\n\nthe _inbox/plan note\n',
    })
    const moved = await move('_inbox/plan.md', 'projects/acme/plan.md')
    expect(moved.value).toEqual({
      from: '_inbox/plan.md',
      to: 'projects/acme/plan.md',
      rewritten: ['a.md', 'c.md'],
      failed: [],
    })
    expect(await store.get('_inbox/plan.md')).toBeNull()
    expect((await store.get('projects/acme/plan.md'))?.source).toBe('# Plan\n\nShip it.\n')
    expect((await store.get('a.md'))?.source).toBe(
      '# A\n\nsee [[projects/acme/plan]] and [[projects/acme/plan|the plan]]\n',
    )
    expect((await store.get('c.md'))?.source).toBe(
      '# C\n\nspelled [[projects/acme/plan.md#Goals]]\n',
    )
    expect((await store.get('b.md'))?.version).toBe(1)
    expect((await store.get('d.md'))?.version).toBe(1)
    // The search index follows the rewrite.
    expect((await store.search('acme', 5)).map(({ path }) => path).sort()).toEqual(['a.md', 'c.md'])
  })

  it('refuses a destination that exists and a source that does not, moving nothing', async () => {
    await seed({ 'a/x.md': '# X\n', 'b/x.md': '# Other X\n' })
    const taken = await move('a/x.md', 'b/x.md')
    expect(taken.error).toBe(true)
    expect(taken.text).toContain('already exists')
    expect((await move('a/missing.md', 'b/y.md')).error).toBe(true)
    await store.write({ path: 'a/gone.md', source: '# Gone\n', baseVersion: 0 })
    await store.write({ path: 'a/gone.md', source: null, baseVersion: 1 })
    expect((await move('a/gone.md', 'b/gone.md')).error).toBe(true)
    expect((await store.get('a/x.md'))?.version).toBe(1)
    expect((await store.get('b/x.md'))?.source).toBe('# Other X\n')
    expect(await store.get('b/y.md')).toBeNull()
  })

  it('refuses paths that are not notes or could escape or hide one', async () => {
    await seed({ 'a.md': '# A\n' })
    for (const to of [
      '../x.md',
      '/abs.md',
      String.raw`a\b.md`,
      '.kore/x.md',
      'a/.hidden/x.md',
      'a//b.md',
      'assets/x.md',
      'Audio-Memos/x.md',
      'x.txt',
      'a.md',
      'b[1].md',
      '',
      3,
    ]) {
      expect((await move('a.md', to)).error, String(to)).toBe(true)
    }
    expect((await move('../a.md', 'b.md')).error).toBe(true)
    expect((await store.get('a.md'))?.version).toBe(1)
    expect(await store.folders()).toEqual([{ folder: '', notes: 1 }])
  })

  it('moves nothing when the note changes while moving', async () => {
    const raced = new RacedStore(fakeD1().binding)
    await raced.ensureSchema()
    await seed({ 'a/x.md': '# X\n', 'l.md': '# L\n\n[[a/x]]\n' }, raced)
    raced.path = 'a/x.md'
    const result = await move('a/x.md', 'b/x.md', raced)
    expect(result.error).toBe(true)
    expect(result.text).toContain('Nothing was moved')
    expect((await raced.get('a/x.md'))?.source).toBe('# X\n\nedited meanwhile\n')
    expect(await raced.get('b/x.md')).toBeNull()
    expect((await raced.get('l.md'))?.source).toBe('# L\n\n[[a/x]]\n')
    expect(await raced.folders()).toEqual([
      { folder: '', notes: 1 },
      { folder: 'a', notes: 1 },
    ])
  })

  it('moves anyway when a linking note changes meanwhile, and names it in failed', async () => {
    const raced = new RacedStore(fakeD1().binding)
    await raced.ensureSchema()
    await seed({ 'a/x.md': '# X\n', 'l.md': '# L\n\n[[a/x]]\n', 'm.md': '# M\n\n[[a/x]]\n' }, raced)
    raced.path = 'l.md'
    const result = await move('a/x.md', 'b/x.md', raced)
    expect(result.value).toEqual({
      from: 'a/x.md',
      to: 'b/x.md',
      rewritten: ['m.md'],
      failed: [{ path: 'l.md', reason: expect.stringContaining('changed while moving') }],
    })
    expect((await raced.get('l.md'))?.source).toBe('# L\n\n[[a/x]]\n\nedited meanwhile\n')
    expect((await raced.get('m.md'))?.source).toBe('# M\n\n[[b/x]]\n')
    expect((await raced.get('b/x.md'))?.source).toBe('# X\n')
  })

  it(`rewrites at most ${MAX_LINK_REWRITES} linking notes and names the rest`, async () => {
    const linkers = Array.from({ length: MAX_LINK_REWRITES + 2 }, (_, index) => `l${index}.md`)
    await seed({
      'a/x.md': '# X\n',
      ...Object.fromEntries(linkers.map((path) => [path, `# ${path}\n\n[[a/x]]\n`])),
    })
    const result = await move('a/x.md', 'b/x.md')
    const value = result.value as {
      rewritten: string[]
      failed: { path: string; reason: string }[]
    }
    expect(value.rewritten).toHaveLength(MAX_LINK_REWRITES)
    expect(value.failed).toHaveLength(2)
    expect(value.failed[0]?.reason).toContain('edit_note')
    expect([...value.rewritten, ...value.failed.map(({ path }) => path)].sort()).toEqual(
      [...linkers].sort(),
    )
  })

  it('logs the move and its link rewrites in the run log', async () => {
    await seed({
      'AGENTS.md': '---\ncyber_brain: "0.5"\n---\n# Brain\n',
      'a/x.md': '# X\n',
      'l.md': '# L\n\n[[a/x]]\n',
    })
    expect((await move('a/x.md', 'b/x.md')).error).toBe(false)
    const runs =
      (await store.get(`System/runs/${new Date().toISOString().slice(0, 7)}.md`))?.source ?? ''
    expect(runs).toContain('- skill: move_note\n')
    expect(runs).toContain('- write: b/x.md | (moved from a/x.md) | # X\n')
    expect(runs).toContain('- write: l.md | (links to a/x.md) | (links to b/x.md)\n')
  })
})

import { beforeEach, describe, expect, it } from 'vitest'
import { type FakeD1, fakeD1 } from './d1-fake'
import { MAX_LINK_REWRITES, linkingNotes } from './move-note'
import { NoteStore, type WriteOutcome, type WritePrecondition, type WriteRequest } from './store'
import { callTool } from './tools'

let store: NoteStore
let fake: FakeD1

beforeEach(async () => {
  fake = fakeD1()
  store = new NoteStore(fake.binding)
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
  it('moves a note, retargets its path links, and leaves no deletion behind', async () => {
    await seed({
      '_inbox/plan.md': '# Plan\n\nShip it.\n',
      // Frontmatter (which the search index leaves out), alias, heading, case.
      'a.md':
        '---\nproject: "[[_inbox/plan]]"\n---\n# A\n\nsee [[_inbox/plan|the plan]] and [[_Inbox/Plan.md#Goals]], by title [[Plan]]\n',
    })
    const moved = await move('_inbox/plan.md', 'projects/acme/plan.md')
    expect(moved.value).toEqual({
      from: '_inbox/plan.md',
      to: 'projects/acme/plan.md',
      rewritten: ['a.md'],
      failed: [],
    })
    expect(await store.get('_inbox/plan.md')).toBeNull()
    expect((await store.get('projects/acme/plan.md'))?.source).toBe('# Plan\n\nShip it.\n')
    expect((await store.get('a.md'))?.source).toBe(
      '---\nproject: "[[projects/acme/plan]]"\n---\n# A\n\nsee [[projects/acme/plan|the plan]] and [[projects/acme/plan.md#Goals]], by title [[Plan]]\n',
    )
    expect((await store.search('acme', 5)).map(({ path }) => path)).toEqual(['a.md'])
    // A move, as a folder move from the app is: in the feed, out of the trash.
    const { changes } = await store.changes(0, 50)
    expect(changes.find(({ path }) => path === '_inbox/plan.md')?.movedTo).toBe(
      'projects/acme/plan.md',
    )
    expect(await store.trash(10)).toEqual([])
  })

  it('refuses a destination that exists and a source that does not, moving nothing', async () => {
    await seed({ 'a/x.md': '# X\n', 'b/x.md': '# Other X\n' })
    const taken = await move('a/x.md', 'b/x.md')
    expect(taken.text).toContain('already exists')
    expect((await move('a/missing.md', 'b/y.md')).error).toBe(true)
    expect((await store.get('a/x.md'))?.version).toBe(1)
    expect((await store.get('b/x.md'))?.source).toBe('# Other X\n')
    expect(await store.get('b/y.md')).toBeNull()
  })

  it('refuses a change of capitals only: on a Mac or an iPhone both names are one file', async () => {
    await seed({ 'Ideas/growth trick.md': '# Growth\n' })
    const { error } = await move('Ideas/growth trick.md', 'ideas/Growth Trick.md')
    expect(error).toBe(true)
    expect(await store.get('Ideas/growth trick.md')).not.toBeNull()
  })

  it('refuses paths that are not notes or could escape or hide one', async () => {
    await seed({ 'a.md': '# A\n' })
    for (const to of [
      '../x.md',
      '/abs.md',
      String.raw`a\b.md`,
      'C:/x.md',
      '.kore/x.md',
      'a/.hidden/x.md',
      'a//b.md',
      'x.txt',
      'a.md',
      'b[1].md',
      '',
      3,
    ]) {
      expect((await move('a.md', to)).error, String(to)).toBe(true)
    }
    expect((await store.get('a.md'))?.version).toBe(1)
  })

  it('moves nothing when the note changes while moving', async () => {
    const raced = new RacedStore(fakeD1().binding)
    await raced.ensureSchema()
    await seed({ 'a/x.md': '# X\n', 'l.md': '# L\n\n[[a/x]]\n' }, raced)
    raced.path = 'a/x.md'
    const result = await move('a/x.md', 'b/x.md', raced)
    expect(result.text).toContain('Nothing was moved')
    expect((await raced.get('a/x.md'))?.source).toBe('# X\n\nedited meanwhile\n')
    expect(await raced.get('b/x.md')).toBeNull()
    expect((await raced.get('l.md'))?.source).toBe('# L\n\n[[a/x]]\n')
  })

  it('moves anyway when a linking note changes meanwhile, and names it in failed', async () => {
    const raced = new RacedStore(fakeD1().binding)
    await raced.ensureSchema()
    await seed({ 'a/x.md': '# X\n', 'l.md': '# L\n\n[[a/x]]\n' }, raced)
    raced.path = 'l.md'
    const result = await move('a/x.md', 'b/x.md', raced)
    expect(result.value).toEqual({
      from: 'a/x.md',
      to: 'b/x.md',
      rewritten: [],
      failed: [{ path: 'l.md', reason: expect.stringContaining('changed while moving') }],
    })
    expect((await raced.get('l.md'))?.source).toBe('# L\n\n[[a/x]]\n\nedited meanwhile\n')
    expect((await raced.get('b/x.md'))?.source).toBe('# X\n')
  })

  it(`rewrites at most ${MAX_LINK_REWRITES} linking notes and names the rest as failed`, async () => {
    const linkers = Array.from({ length: MAX_LINK_REWRITES + 2 }, (_, index) => `l${index}.md`)
    await seed({
      'a/x.md': '# X\n',
      ...Object.fromEntries(linkers.map((path) => [path, `# ${path}\n\n[[a/x]]\n`])),
    })
    const value = (await move('a/x.md', 'b/x.md')).value as {
      rewritten: string[]
      failed: { path: string; reason: string }[]
    }
    expect(value.rewritten).toHaveLength(MAX_LINK_REWRITES)
    expect(value.failed).toHaveLength(2)
    expect(value.failed[0]?.reason).toContain(`at most ${linkingNotes}`)
    expect([...value.rewritten, ...value.failed.map(({ path }) => path)].sort()).toEqual(
      [...linkers].sort(),
    )
    for (const { path } of value.failed) {
      expect((await store.get(path))?.source).toContain('[[a/x]]')
    }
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

  it('finds a link that sits only in frontmatter, through edits and tombstones', async () => {
    await seed({
      'hub/deep.md': '# Deep\n',
      'up.md': '---\nup: "[[hub/deep]]"\n---\n# Up\n\nNo body link.\n',
      'prose.md': '# Prose\n\nThe folder hub/deep is mentioned, not linked.\n',
      'gone.md': '---\nup: "[[hub/deep]]"\n---\n# Gone\n',
    })
    const gone = await store.get('gone.md')
    await store.write({ path: 'gone.md', source: null, baseVersion: gone?.version ?? 0 })
    // An edit replaces the indexed frontmatter: the old value no longer matches.
    const up = await store.get('up.md')
    await store.write({
      path: 'up.md',
      source: '---\nup: "[[hub/deep]]"\nstatus: live\n---\n# Up\n',
      baseVersion: up?.version ?? 0,
    })
    expect((await store.mentioning('hub/deep.md', 10)).map(({ path }) => path)).toEqual(['up.md'])
    fake.sqlite.prepare(`INSERT INTO notes_meta(notes_meta) VALUES ('integrity-check')`).run()

    const moved = await move('hub/deep.md', 'archive/deep.md')
    expect(moved.value).toMatchObject({ rewritten: ['up.md'], failed: [] })
    expect((await store.get('up.md'))?.source).toContain('up: "[[archive/deep]]"')
    expect(await store.mentioning('hub/deep.md', 10)).toEqual([])
    fake.sqlite.prepare(`INSERT INTO notes_meta(notes_meta) VALUES ('integrity-check')`).run()
  })

  it('indexes the frontmatter of notes already stored when the index first appears', async () => {
    await seed({ 'hub/deep.md': '# Deep\n', 'up.md': '---\nup: "[[hub/deep]]"\n---\n# Up\n' })
    // A database from before the index: no table, no seed mark.
    fake.sqlite.exec(
      `DROP TABLE notes_meta; DELETE FROM counters WHERE name = 'notes_meta';
       DROP TRIGGER notes_meta_ai; DROP TRIGGER notes_meta_ad; DROP TRIGGER notes_meta_au;`,
    )
    await store.ensureSchema()
    expect((await store.mentioning('hub/deep.md', 10)).map(({ path }) => path)).toEqual(['up.md'])
    // A second isolate's schema run does not index it twice.
    await store.ensureSchema()
    const rows = fake.sqlite
      .prepare(`SELECT count(*) AS n FROM notes_meta WHERE notes_meta MATCH 'deep'`)
      .get() as { n: number }
    expect(rows.n).toBe(1)
  })
})

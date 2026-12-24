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

  it('takes links by name along when the file gets another name', async () => {
    await seed({
      'work/Old plan.md': '# Old plan\n\nback to [[Old plan#Goals]]\n',
      'a.md':
        '---\nup: "[[Old plan]]"\n---\n# A\n\n[[old plan|Old plan]] [[Old plan.md#Goals|mine]] ![[work/Old plan]] [[Old plans]]\n\n`[[Old plan]]`\n\n| a |\n| - |\n| [[Old plan\\|x]] |\n',
      'planning.md': '# Planning\n\nOld plan, [[Old plans]]\n',
    })
    const moved = await move('work/Old plan.md', 'work/New plan.md')
    expect(moved.value).toMatchObject({ rewritten: ['a.md'], failed: [] })
    expect((await store.get('a.md'))?.source).toBe(
      '---\nup: "[[New plan]]"\n---\n# A\n\n[[New plan|New plan]] [[New plan.md#Goals|mine]] ![[work/New plan]] [[Old plans]]\n\n`[[Old plan]]`\n\n| a |\n| - |\n| [[New plan\\|x]] |\n',
    )
    expect((await store.get('work/New plan.md'))?.source).toBe(
      '# Old plan\n\nback to [[New plan#Goals]]\n',
    )
  })

  it('leaves a name two notes have, and says so', async () => {
    await seed({
      'a/Plan.md': '# Plan\n',
      'b/Plan.md': '# Plan\n',
      'l.md': '# L\n\n[[Plan]] [[a/Plan]]\n',
    })
    const moved = await move('a/Plan.md', 'a/Roadmap.md')
    expect(moved.value).toMatchObject({
      rewritten: ['l.md'],
      failed: [{ path: 'l.md', reason: expect.stringContaining('b/Plan.md') }],
    })
    expect((await store.get('l.md'))?.source).toBe('# L\n\n[[Plan]] [[a/Roadmap]]\n')
  })

  it('writes the path where another note has the new name', async () => {
    await seed({
      'a/Old.md': '# Old\n',
      'b/New.md': '# New\n',
      'l.md': '# L\n\n[[Old]] [[New]]\n',
    })
    expect((await move('a/Old.md', 'a/New.md')).error).toBe(false)
    expect((await store.get('l.md'))?.source).toBe('# L\n\n[[a/New]] [[New]]\n')
  })

  it('leaves links by a title that stays', async () => {
    await seed({ 'notes/plan.md': '# Plan\n', 'l.md': '# L\n\n[[Plan]]\n' })
    expect((await move('notes/plan.md', 'notes/road-map.md')).value).toMatchObject({
      rewritten: [],
      failed: [],
    })
    expect((await store.get('l.md'))?.source).toBe('# L\n\n[[Plan]]\n')
  })

  it("names a note at the vault's top by its name", async () => {
    await seed({ 'a/x.md': '# X\n', 'l.md': '# L\n\n[[a/x|the x]]\n' })
    expect((await move('a/x.md', 'x.md')).value).toMatchObject({ rewritten: ['l.md'], failed: [] })
    expect((await store.get('l.md'))?.source).toBe('# L\n\n[[x|the x]]\n')
  })

  /** Moves in a vault of `files`; what `l.md` says after, and the paths that failed. */
  async function linkAfter(files: Record<string, string>, from: string, to: string) {
    await seed(files)
    const moved = await move(from, to)
    expect(moved.error).toBe(false)
    const failed = (moved.value as { failed: { path: string }[] }).failed.map(({ path }) => path)
    return { link: (await store.get('l.md'))?.source, failed }
  }

  it.each<[string, Record<string, string>, string[], string]>([
    [
      'a dot in the new name',
      { 'a/Plan.md': '# P\n', 'l.md': '[[a/Plan]] [[Plan]]' },
      ['a/Plan.md', 'b/Release 1.2.md'],
      '[[b/Release 1.2.md]] [[Release 1.2]]',
    ],
    [
      'a dotted name that only moves',
      { 'a/Dr. Who.md': '# W\n', 'l.md': '[[a/Dr. Who.md|w]] [[Dr. Who]]' },
      ['a/Dr. Who.md', 'b/Dr. Who.md'],
      '[[b/Dr. Who.md|w]] [[Dr. Who]]',
    ],
    [
      'the vault top, where another note has the name',
      { 'a/x.md': '# A\n', 'b/x.md': '# B\n', 'l.md': '[[a/x]] [[x]]' },
      ['a/x.md', 'x.md'],
      '[[/x]] [[x]]',
    ],
    [
      'a title that has the old name',
      { 'Plan.md': '# Budget\n', 'b/z.md': '# Plan\n', 'l.md': '[[Plan]] [[/Plan]]' },
      ['Plan.md', 'Roadmap.md'],
      '[[Plan]] [[Roadmap]]',
    ],
    [
      'an alias that has the old name',
      { 'a/Plan.md': '# B\n', 'z.md': '---\naliases: [Plan]\n---\n# Z\n', 'l.md': '[[Plan]]' },
      ['a/Plan.md', 'a/Roadmap.md'],
      '[[Plan]]',
    ],
    [
      'an alias that has the new name',
      { 'a/Plan.md': '# Plan\n', 'z.md': '---\naliases:\n  - Roadmap\n---\n', 'l.md': '[[Plan]]' },
      ['a/Plan.md', 'a/Roadmap.md'],
      '[[a/Roadmap]]',
    ],
    [
      'spellings of one name',
      {
        'a/my_plàn.md': '# P\n',
        'l.md': '[[ my_plàn ]] [[/a/my_plàn]] [[my\\_plàn]] [[MY_PLÀN]] [[my_pla\u{300}n#Goals]]',
      },
      ['a/my_plàn.md', 'a/New.md'],
      '[[New]] [[a/New]] [[New]] [[New]] [[New#Goals]]',
    ],
    [
      'spaces around the name',
      { 'a/Plan.md': '# P\n', 'l.md': '[[   Plan  ]] [[  /a/Plan]]' },
      ['a/Plan.md', 'a/New.md'],
      '[[New]] [[a/New]]',
    ],
  ])('links follow: %s', async (_case, files, [from = '', to = ''], expected) => {
    expect(await linkAfter(files, from, to)).toEqual({
      link: expected,
      failed: [],
    })
  })

  it.each<[string, Record<string, string>, string[]]>([
    [
      'capitals and accents share a name',
      { 'a/Café.md': '# A\n', 'b/CAFÉ.md': '# B\n', 'l.md': '[[Café]]' },
      ['a/Café.md', 'a/Bar.md'],
    ],
    [
      'a note at the top shares its name',
      { 'Plan.md': '# A\n', 'b/Plan.md': '# B\n', 'l.md': '[[Plan]]' },
      ['Plan.md', 'Roadmap.md'],
    ],
    [
      'the new name would end the property',
      { 'a/Plan.md': '# A\n', 'l.md': "---\nup: '[[Plan]]'\nstatus: on\n---\n" },
      ['a/Plan.md', "a/Mario's plan.md"],
    ],
    [
      'the new name would end a property with an apostrophe before the link',
      { 'a/Plan.md': '# A\n', 'l.md': '---\nup: "Mario\'s [[Plan]]"\n---\n' },
      ['a/Plan.md', 'a/The "big" plan.md'],
    ],
  ])(
    'a link that may be wrong stays and is named: %s',
    async (_case, files, [from = '', to = '']) => {
      expect(await linkAfter(files, from, to)).toEqual({
        link: files['l.md'],
        failed: ['l.md'],
      })
    },
  )

  it('names the moved note itself when its own link may mean another', async () => {
    const files = { 'a/Plan.md': '# A\n\n[[Plan#Goals]]\n', 'b/Plan.md': '# B\n', 'l.md': 'x' }
    expect((await linkAfter(files, 'a/Plan.md', 'a/Bar.md')).failed).toEqual(['a/Bar.md'])
  })

  it('finds the one link among hundreds of notes with the same word', async () => {
    const files: Record<string, string> = { 'a/Plan.md': '# P\n', 'l.md': '[[Plan]]' }
    for (let index = 0; index < 220; index += 1) {
      files[`a${index}.md`] = 'the plan is fine'
    }
    expect((await linkAfter(files, 'a/Plan.md', 'a/Bar.md')).link).toBe('[[Bar]]')
  })

  it('finds the one link to a name in another script among hundreds that say it', async () => {
    const files: Record<string, string> = { 'a/План.md': '# P\n' }
    for (let index = 0; index < 220; index += 1) {
      files[`a${index}.md`] = 'план [[Other]]'
    }
    files['l.md'] = '[[План]]'
    expect((await linkAfter(files, 'a/План.md', 'a/Bar.md')).link).toBe('[[Bar]]')
  })

  it("spends no rewrite on links by name when a note at the vault's top only moves", async () => {
    const files: Record<string, string> = { 'Plan.md': '# P\n' }
    for (let index = 0; index <= MAX_LINK_REWRITES; index += 1) {
      files[`a${index}.md`] = '[[Plan]]'
    }
    files['l.md'] = '[[/Plan]]'
    expect(await linkAfter(files, 'Plan.md', 'b/Plan.md')).toEqual({
      link: '[[b/Plan]]',
      failed: [],
    })
  })

  it('refuses a name no link can spell', async () => {
    await seed({ 'a/Plan.md': '# P\n', 'l.md': '[[Plan]]' })
    expect((await move('a/Plan.md', 'C# notes.md')).error).toBe(true)
    expect(await store.get('a/Plan.md')).not.toBeNull()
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

  it('refuses a change of capitals only: on a Mac both names are one file', async () => {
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
    expect((await store.mentioning('hub/deep', 10)).map(({ path }) => path)).toEqual(['up.md'])
    fake.sqlite.prepare(`INSERT INTO notes_meta(notes_meta) VALUES ('integrity-check')`).run()

    const moved = await move('hub/deep.md', 'archive/deep.md')
    expect(moved.value).toMatchObject({ rewritten: ['up.md'], failed: [] })
    expect((await store.get('up.md'))?.source).toContain('up: "[[archive/deep]]"')
    expect(await store.mentioning('hub/deep', 10)).toEqual([])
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
    expect((await store.mentioning('hub/deep', 10)).map(({ path }) => path)).toEqual(['up.md'])
    // A second isolate's schema run does not index it twice.
    await store.ensureSchema()
    const rows = fake.sqlite
      .prepare(`SELECT count(*) AS n FROM notes_meta WHERE notes_meta MATCH 'deep'`)
      .get() as { n: number }
    expect(rows.n).toBe(1)
  })
})

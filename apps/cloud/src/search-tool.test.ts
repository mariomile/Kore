import { beforeEach, describe, expect, it } from 'vitest'
import { OWNER } from './caller'
import { fakeD1 } from './d1-fake'
import { pathsFound } from './search-stub'
import { knownNote, notesOn, QUESTIONS, writeSearchVault } from './search-vault'
import { NoteStore } from './store'
import { callTool } from './tools'

interface Hit {
  path: string
  title: string
  tags?: string
  updatedAt: string
  matched?: string
  partial?: true
  section?: string
  snippet?: string
}

interface Page {
  results: Hit[]
  nextCursor?: string
  emptyFolders?: string[]
}

let store: NoteStore

async function search(args: Record<string, unknown>): Promise<Page> {
  const { isError, content } = await callTool(store, 'search', args, OWNER)
  const text = content[0]?.text ?? ''
  expect(isError ?? false, text).toBe(false)
  const page: Page = JSON.parse(text)
  return page
}

async function refusal(args: Record<string, unknown>): Promise<string> {
  const { isError, content } = await callTool(store, 'search', args, OWNER)
  expect(isError).toBe(true)
  return content[0]?.text ?? ''
}

function paths({ results }: Page): string[] {
  return results.map(({ path }) => path)
}

async function write(notes: Readonly<Record<string, string>>): Promise<void> {
  await store.writeMany(
    Object.entries(notes).map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
}

beforeEach(async () => {
  let minute = 0
  store = new NoteStore(fakeD1().binding, () =>
    new Date(Date.UTC(2026, 11, 1, 9, (minute += 1))).toISOString(),
  )
  await store.ensureSchema()
})

describe('what a search finds', () => {
  beforeEach(async () => {
    await writeSearchVault(store)
  })

  it('finds what bears on a question, the best of it first', async () => {
    let precision = 0
    let recall = 0
    for (const { query, subject } of QUESTIONS) {
      const found = await pathsFound(store, query, 10)
      const wanted = notesOn(subject)
      const count = (among: readonly string[]) =>
        wanted.filter((path) => among.includes(path)).length
      precision += count(found.slice(0, 5)) / Math.min(5, Math.max(1, found.length))
      recall += count(found) / wanted.length
    }
    // Before the filters and the partial matches: 0.56 and 0.75.
    expect(precision / QUESTIONS.length).toBeGreaterThanOrEqual(0.78)
    expect(recall / QUESTIONS.length).toBe(1)
  })

  it('finds the note the owner wrote first in the folder or type asked for', async () => {
    for (const { query, subject } of QUESTIONS) {
      expect(paths(await search({ query, in: ['Knowledge'] }))[0]).toBe(knownNote(subject))
      const typed = paths(await search({ query, types: ['concept'], limit: 50 }))
      expect(typed[0]).toBe(knownNote(subject))
      // A daily that only mentions the tag is no concept.
      expect(typed.every((path) => path.startsWith('Knowledge/'))).toBe(true)
    }
  })

  it('looks only at the sources, or everywhere but there', async () => {
    const sources = await search({ query: 'fundraising', in: ['/Input/'], tags: ['source'] })
    expect(paths(sources)).toEqual(['Input/Fundraising (book).md'])
    const rest = await search({ query: 'launch', not_in: ['Input', 'Scripts'], daily: false })
    expect(paths(rest)).toEqual([knownNote('Launch checklist'), 'Meetings/On Launch checklist.md'])
  })

  it('leaves the run log and the inbox out unless asked for them', async () => {
    const everywhere = paths(await search({ query: 'fundraising', limit: 50 }))
    expect(everywhere.some((path) => path.startsWith('System/'))).toBe(false)
    expect(paths(await search({ query: 'fundraising', in: ['System/runs'] }))).toEqual([
      'System/runs/2026-11.md',
    ])
    expect(paths(await search({ query: 'fundraising', in: ['System/memory/inbox/ada'] }))).toEqual([
      'System/memory/inbox/ada/2026-11-10.md',
    ])
  })

  it('names the section a long note matches in', async () => {
    const { results } = await search({ query: 'retention flattens', in: ['Meetings'] })
    expect(results[0]).toMatchObject({
      path: 'Meetings/On Product market fit.md',
      section: 'Product market fit so far',
    })
    expect(results[0]?.snippet).toContain('Retention that flattens')
    // A short note is read whole as cheaply.
    const { results: short } = await search({ query: 'retention flattens', in: ['Knowledge'] })
    expect(short[0]).not.toHaveProperty('section')
  })

  it('goes through every note once, page after page', async () => {
    const all = paths(await search({ query: 'the', limit: 50 }))
    expect(all.length).toBeGreaterThan(20)
    for (const filter of [{}, { types: ['Meeting'] }, { properties: { reviewed: {} } }]) {
      const whole = paths(await search({ query: 'the', limit: 50, ...filter }))
      const seen: string[] = []
      let cursor: string | undefined
      do {
        const page: Page = await search({ query: 'the', limit: 3, ...filter, cursor })
        seen.push(...paths(page))
        cursor = page.nextCursor
      } while (cursor !== undefined)
      expect(seen).toEqual(whole)
    }
  })

  it('refuses a cursor once the vault changed, or for another search', async () => {
    const { nextCursor } = await search({ query: 'the', limit: 3 })
    expect(await refusal({ query: 'plan', cursor: nextCursor })).toContain('another search')
    await write({ 'New.md': 'the new one\n' })
    expect(await refusal({ query: 'the', cursor: nextCursor })).toContain('STALE_CURSOR')
  })
})

describe('words', () => {
  it('puts the note that goes by the very words first, and all of its namesakes', async () => {
    await write({
      'a/Plan.md': '# Plan\n\nThe first.\n',
      'b/PLAN.md': '# PLAN\n\nThe second.\n',
      'c/Plan plan plan.md': '# Plan plan plan\n\nplan plan plan\n',
      'd/Other.md': '---\naliases: [Plan]\n---\n# Other\n\nNothing of it.\n',
    })
    expect(paths(await search({ query: 'plan' }))).toEqual([
      'a/Plan.md',
      'b/PLAN.md',
      'c/Plan plan plan.md',
    ])
    expect(paths(await search({ query: 'b/PLAN.md' }))[0]).toBe('b/PLAN.md')
  })

  it('takes accents, capitals and word forms as one', async () => {
    await write({ 'a.md': '# A\n\nLa città cambia i prezzi.\n' })
    for (const query of ['citta', 'CITTÀ', 'prezz', 'cambia citta']) {
      expect(paths(await search({ query })), query).toEqual(['a.md'])
    }
  })

  it('takes a phrase as it stands and leaves out what is unwanted', async () => {
    await write({
      'a.md': 'The market fits the product.\n',
      'b.md': 'A product market fit story.\n',
      'c.md': 'A product market fit story for e-mail and trains.\n',
    })
    expect(paths(await search({ query: '"product market fit"' })).toSorted()).toEqual([
      'b.md',
      'c.md',
    ])
    expect(paths(await search({ query: '"product market fit" -trains' }))).toEqual(['b.md'])
    expect(paths(await search({ query: 'story -"and trains"' }))).toEqual(['b.md'])
    expect(paths(await search({ query: 'e-mail' }))).toEqual(['c.md'])
    expect(await refusal({ query: '-trains' })).toContain('needs a word')
  })

  it('is never broken by what the words hold', async () => {
    await write({ 'a.md': 'AND of NEAR things: 100% "quoted" (text) [[link]] C++\n' })
    for (const query of ['AND', 'NEAR(', '"', '100%', 'C++', '*', '🙂', '- -', 'a:b', "l'or'"]) {
      await search({ query })
    }
    expect(paths(await search({ query: 'AND NEAR' }))).toEqual(['a.md'])
  })

  it('says which notes hold only some of the words, and only when few hold them all', async () => {
    await write({
      'both.md': 'red green\n',
      'red.md': 'red\n',
      'green.md': 'green\n',
    })
    const { results } = await search({ query: 'red green' })
    expect(results.map(({ path, partial }) => [path, partial])).toEqual([
      ['both.md', undefined],
      ['red.md', true],
      ['green.md', true],
    ])
    await write({ 'both 2.md': 'red green\n', 'both 3.md': 'green red\n' })
    expect((await search({ query: 'red green' })).results.some(({ partial }) => partial)).toBe(
      false,
    )
  })
})

describe('filters', () => {
  beforeEach(async () => {
    await write({
      'tags/task.md': '---\nkore: tag\naliases: [Job]\n---\n# Task\n',
      'tags/bug.md': '---\nkore: tag\nextends: [task]\n---\n# Bug\n',
      'Work/One.md':
        '---\ntags: [Task, area/home]\nstatus: Open\ndue: 2026-12-10\nowner: "[[People/Ada Rossi|Ada]]"\ncost: 40\n---\n# One\n\npaint\n',
      'Work/Two.md':
        '---\ntags: [Bug, area]\nstatus: [paused, late]\ndue: 2026-12-20T10:00\nowner: "[[Ada Rossi]]"\ncost: 120\n---\n# Two\n\npaint\n',
      'Workshop/Three.md': '---\ntags: [type/task, area-51]\n---\n# Three\n\npaint #task\n',
      'daily/2026-12-10.md': 'paint, and a #task\n',
      'daily/2026-12-11.md': 'paint\n',
    })
  })

  it.each([
    [{ in: ['Work'] }, ['Work/One.md', 'Work/Two.md']],
    [{ in: ['Work/One.md', 'Workshop'] }, ['Work/One.md', 'Workshop/Three.md']],
    [{ types: ['task'] }, ['Work/One.md', 'Work/Two.md', 'Workshop/Three.md']],
    [{ types: ['Job'], not_in: ['Workshop'] }, ['Work/One.md', 'Work/Two.md']],
    [{ types: ['bug'] }, ['Work/Two.md']],
    [{ tags: ['area'] }, ['Work/One.md', 'Work/Two.md']],
    [{ tags: ['#Area/Home', 'task'] }, ['Work/One.md']],
    [{ any_tag: ['area/home', 'bug'] }, ['Work/One.md', 'Work/Two.md']],
    [{ properties: { status: 'open' } }, ['Work/One.md']],
    [{ properties: { Status: ['open', 'late'] } }, ['Work/One.md', 'Work/Two.md']],
    [{ properties: { owner: 'Ada Rossi' } }, ['Work/One.md', 'Work/Two.md']],
    [{ properties: { owner: '[[Ada Rossi]]', cost: 40 } }, ['Work/One.md']],
    [{ properties: { cost: { from: 50 } } }, ['Work/Two.md']],
    [{ properties: { due: { from: '2026-12-11', to: '2026-12-20' } } }, ['Work/Two.md']],
    [{ properties: { due: {} } }, ['Work/One.md', 'Work/Two.md']],
    [{ daily: true }, ['daily/2026-12-10.md', 'daily/2026-12-11.md']],
    [{ daily: { from: '2026-12-11' } }, ['daily/2026-12-11.md']],
    [{ updated: { from: '2026-12-02' } }, []],
    [
      { updated: { to: '2026-12-01' }, daily: false },
      ['Work/One.md', 'Work/Two.md', 'Workshop/Three.md'],
    ],
  ])('%j', async (filter, expected) => {
    expect(paths(await search({ query: 'paint', ...filter })).toSorted()).toEqual(expected)
    const listed = paths(await search({ ...filter, limit: 50 }))
    expect(listed.filter((path) => !path.startsWith('tags/')).toSorted()).toEqual(expected)
  })

  it('lists the newest first when there are no words', async () => {
    await store.write({ path: 'Late.md', source: 'late\n', baseVersion: 0 })
    const { results } = await search({ limit: 1 })
    expect(results[0]).toEqual({ path: 'Late.md', title: 'Late', updatedAt: expect.any(String) })
  })

  it('tells a folder with nothing in it from a search with no answer', async () => {
    expect(await search({ query: 'paint', in: ['Wrok', 'tags'] })).toEqual({
      results: [],
      emptyFolders: ['Wrok'],
    })
  })

  it('refuses a type the vault does not have, and what makes no sense', async () => {
    expect(await refusal({ types: ['Chore'] })).toContain('UNKNOWN_TYPE')
    expect(await refusal({ updated: { from: '2026-02-31' } })).toContain('calendar')
    expect(await refusal({ in: 'Work' })).toContain('in')
    expect(await refusal({ folder: 'Work' })).toContain('folder')
  })
})

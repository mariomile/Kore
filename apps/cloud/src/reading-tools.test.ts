import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

/** Twenty lines of a hundred characters: about 500 tokens. */
const LINES = Array.from({ length: 20 }, (_, index) => `${index + 1} `.padEnd(99, 'x'))

let store: NoteStore

beforeEach(async () => {
  store = new NoteStore(fakeD1().binding)
  await store.ensureSchema()
  await store.writeMany(
    Object.entries({
      'daily/2026-05-04.md': '# Monday\n',
      'notes/atlas.md':
        '---\nstatus: active\n---\n# Atlas\n\nSee [[Orion]].\n\n## Plan\n\nShip in May.\n\n### Risks\n\nRain.\n\n## Log\n\nKickoff.\n',
      'notes/long.md': LINES.join('\n'),
      'notes/orion.md': '# Orion\n',
      ...Object.fromEntries(
        Array.from({ length: 8 }, (_, index) => [`notes/n${index}.md`, `# Note ${index}\n`]),
      ),
    }).map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
})

async function call(tool: string, args: Record<string, unknown>) {
  const { content, isError } = await callTool(store, tool, args)
  const text = content[0]?.text ?? ''
  return isError === true ? text : (JSON.parse(text) as Record<string, unknown>)
}

describe('read_note', () => {
  it('gives a short note whole, with the notes worth following', async () => {
    const note = await call('read_note', { note: 'Orion' })
    expect(note).toMatchObject({
      path: 'notes/orion.md',
      content: '# Orion\n',
      follow: [{ note: 'notes/atlas.md' }],
    })
    expect(note).not.toHaveProperty('nextLine')
  })

  it('gives a long note a page at a time, no line missing or twice', async () => {
    const pages: string[] = []
    let line: unknown = 1
    while (line !== undefined) {
      const page = await call('read_note', {
        note: 'notes/long.md',
        max_tokens: 150,
        from_line: line,
      })
      expect(page).toHaveProperty('content')
      const { content, nextLine } = page as Record<string, unknown>
      pages.push(content as string)
      line = nextLine
    }
    expect(pages.length).toBeGreaterThan(1)
    expect(pages.join('\n').split(/\n+/)).toEqual(LINES)
  })

  it('gives only the part asked for', async () => {
    expect(await call('read_note', { note: 'Atlas', only: 'properties' })).toMatchObject({
      properties: 'status: active',
    })
    const outline = await call('read_note', { note: 'Atlas', only: 'outline' })
    expect(outline).toHaveProperty('outline')
    expect(outline).not.toHaveProperty('content')
    const section = await call('read_note', { note: 'Atlas', section: 'plan' })
    expect(section).toMatchObject({
      content: expect.stringMatching(/^## Plan[\s\S]*Rain\.\s*$/) as string,
    })
    expect(section).not.toHaveProperty('follow')
  })

  it('gives as much of a long outline, or of one long line, as it is let', async () => {
    const source = Array.from({ length: 50 }, (_, index) => `## Part ${index}\n`).join('\n')
    await store.write({ path: 'notes/parts.md', source, baseVersion: 0 })
    await store.write({ path: 'notes/line.md', source: `${'x'.repeat(5000)}\nend`, baseVersion: 0 })

    const outline = await call('read_note', { note: 'Parts', only: 'outline', max_tokens: 10 })
    expect(outline).toMatchObject({
      outline: '1 ## Part 0\n3 ## Part 1\n5 ## Part 2\n',
      omitted: expect.any(Number) as number,
    })
    const cut = await call('read_note', { note: 'notes/line.md', max_tokens: 10 })
    expect(cut).toMatchObject({ content: 'x'.repeat(40), nextLine: 2, omitted: 4961 })
  })

  it('takes one part at a time', async () => {
    const args = { note: 'Atlas', only: 'outline', section: 'Plan' }
    expect(await call('read_note', args)).toContain('not both')
  })

  it('says where the headings are when it has no such section', async () => {
    expect(await call('read_note', { note: 'Atlas', section: 'Budget' })).toContain('outline')
  })
})

describe('read_notes', () => {
  it('reads twelve notes in one call, in order, two of them not there', async () => {
    const names = [
      'Orion',
      'Nowhere',
      '2026-05-04',
      ...Array.from({ length: 7 }, (_, index) => `notes/n${index}.md`),
      'notes/gone.md',
      'Atlas',
    ]
    const { notes } = (await call('read_notes', { notes: names })) as { notes: object[] }

    expect(notes).toHaveLength(12)
    expect(notes[0]).toMatchObject({ path: 'notes/orion.md', content: '# Orion\n' })
    expect(notes[1]).toMatchObject({ note: 'Nowhere', error: 'NOT_FOUND' })
    expect(notes[2]).toMatchObject({ path: 'daily/2026-05-04.md' })
    expect(notes[9]).toMatchObject({ path: 'notes/n6.md', revision: 1 })
    expect(notes[10]).toMatchObject({ note: 'notes/gone.md', error: 'NOT_FOUND' })
    expect(notes[11]).toMatchObject({ path: 'notes/atlas.md' })
  })

  it('cuts each note at its own limit', async () => {
    const { notes } = (await call('read_notes', {
      notes: ['notes/long.md', 'Orion'],
      max_tokens: 100,
    })) as { notes: object[] }
    expect(notes[0]).toHaveProperty('nextLine')
    expect(notes[1]).not.toHaveProperty('nextLine')
  })

  it('hands over no more than one answer can hold, and says what is left', async () => {
    const line = `${'x'.repeat(99)}\n`
    const names = Array.from({ length: 12 }, (_, index) => `notes/big${index}.md`)
    await store.writeMany(names.map((path) => ({ path, source: line.repeat(500), baseVersion: 0 })))
    const { notes } = (await call('read_notes', { notes: names, max_tokens: 1_000_000 })) as {
      notes: { content: string; nextLine?: number }[]
    }
    const read = notes.map(({ content }) => content.length)
    expect(read.reduce((sum, length) => sum + length)).toBe(80_000)
    expect(notes[0]).not.toHaveProperty('nextLine')
    expect(notes[1]).toMatchObject({ nextLine: 301 })
    expect(notes[11]).toMatchObject({ path: names[11], content: '', nextLine: 1 })
  })

  it('refuses no notes and too many', async () => {
    expect(await call('read_notes', { notes: [] })).toContain('1 to 20')
    expect(await call('read_notes', { notes: Array(21).fill('Atlas') })).toContain('1 to 20')
  })
})

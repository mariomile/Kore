import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

let store: NoteStore
let minute = 0

beforeEach(async () => {
  minute = 0
  store = new NoteStore(fakeD1().binding, () =>
    new Date(Date.UTC(2026, 11, 1, 9, minute)).toISOString(),
  )
  await store.ensureSchema()
})

/** Writes each note a minute after the one before, so the last is the newest. */
async function seed(notes: Record<string, string>): Promise<void> {
  for (const [path, source] of Object.entries(notes)) {
    minute += 1
    await store.write({ path, source, baseVersion: 0 })
  }
}

async function call<Value>(name: string, args: Record<string, unknown>): Promise<Value> {
  const result = await callTool(store, name, args)
  expect(result.isError).toBeUndefined()
  return JSON.parse(result.content[0]?.text ?? '') as Value
}

async function follow(note: string): Promise<[string, string][]> {
  const read = await call<{ follow: { note: string; why: string }[] }>('read_note', { note })
  return read.follow.map((entry) => [entry.note, entry.why])
}

describe('read_note', () => {
  it('comes with the notes to follow and why', async () => {
    await seed({
      'People/Ada.md': '# Ada\n',
      'Knowledge/Offline first.md': '# Offline first\n',
      'Meetings/Kick-off.md': '---\ntags: [type/meeting]\nproject: "[[Atlas]]"\n---\n# Kick-off\n',
      'Meetings/Pricing.md':
        '---\ntags: [type/meeting]\nproject: "[[Projects/Atlas|Atlas]]"\n---\n# Pricing\n',
      'daily/2026-12-01.md': 'Worked on [[Atlas]]\n',
      'Weekly.md': '# Weekly\n\nAbout [[Atlas#Goals|the maps]].\n',
      'Atlases.md': '# Atlases\n\nNot [[Atlas maps]], and `Atlas` alone is no link.\n',
      'Projects/Atlas.md':
        '---\nowner: "[[Ada]]"\n---\n# Atlas\n\nSee [[Offline first]] and [[Nobody yet]].\n',
    })
    expect(await follow('Atlas')).toEqual([
      ['People/Ada.md', 'owner'],
      ['Meetings/Pricing.md', 'latest meeting of 2'],
      ['Weekly.md', 'linked in the text'],
      ['Knowledge/Offline first.md', 'linked in the text'],
    ])
  })

  it('sends to the newer version, and never to a replaced one', async () => {
    await seed({
      'Plan 2025.md': '# Plan 2025\n',
      'Plan 2026.md': '---\nsupersedes: "[[Plan 2025]]"\n---\n# Plan 2026\n',
      'Old call.md': '---\nstatus: superseded\n---\n# Old call\n\n[[Plan 2026]]\n',
      'Team.md': '# Team\n\n[[Plan 2025]] and [[Plan 2026]]\n',
    })
    expect(await follow('Plan 2025')).toEqual([
      ['Plan 2026.md', 'newer version of this note'],
      ['Team.md', 'linked in the text'],
    ])
    expect(await follow('Team')).toEqual([['Plan 2026.md', 'linked in the text']])
    expect(await follow('Plan 2026')).toEqual([['Team.md', 'linked in the text']])
  })

  it('reaches a note by its alias, and gives a shared name to one note', async () => {
    await seed({
      'A/Plan.md': '# Plan\n',
      'B/Plan.md': '# Plan\n',
      'Rome.md': '---\naliases: [Città Eterna]\n---\n# Rome\n',
      'Trip.md': '# Trip\n\n[[Città Eterna]] with the [[Plan]].\n',
    })
    expect((await follow('Trip')).map(([path]) => path).sort()).toEqual(['A/Plan.md', 'Rome.md'])
    expect(await follow('Rome')).toEqual([['Trip.md', 'linked in the text']])
    expect(await follow('A/Plan.md')).toEqual([['Trip.md', 'linked in the text']])
    expect(await follow('B/Plan.md')).toEqual([])
    expect(await call('read_note', { note: 'A/Plan.md' })).toMatchObject({
      sameTitle: ['B/Plan.md'],
    })
    expect(await call('read_note', { note: 'Rome' })).not.toHaveProperty('sameTitle')
  })
})

describe('links between notes', () => {
  it('reach a note by its file name, whatever its capitals and accents', async () => {
    await seed({
      'Projects/atlas-2026.md': '# Atlas\n',
      'Places/Élan.md': '# Élan\n',
      'Trip.md': '---\nplace: "[[élan]]"\n---\n# Trip\n\nFor [[Atlas-2026]].\n',
    })
    expect(await follow('Trip')).toEqual([
      ['Places/Élan.md', 'place'],
      ['Projects/atlas-2026.md', 'linked in the text'],
    ])
    expect(await follow('Places/Élan.md')).toEqual([['Trip.md', 'note, with this as place']])
  })

  it.each([
    ['Èlia', 'Elia Rossi'],
    ['E\u{300}lia', 'Elia Rossi'],
    ['ΟΔΟΣ', 'Street'],
    ['Ёлка', 'Tree'],
  ])('reach a file called %s under another title, as move_note does', async (stem, title) => {
    const path = `People/${stem}.md`
    const key = stem.normalize('NFC').toLowerCase()
    await seed({
      [path]: `# ${title}\n`,
      'Written.md': `# Written\n\nWith [[${stem}]].\n`,
      'Typed.md': `---\nwith: "[[${key}]]"\n---\n# Typed\n`,
      'Loud.md': `# Loud\n\nWith [[${stem.normalize('NFC').toUpperCase()}|them]].\n`,
    })
    const linking = ['Loud.md', 'Typed.md', 'Written.md']
    for (const note of linking) {
      expect((await follow(note)).map(([linked]) => linked)).toEqual([path])
    }
    const { notes } = await call<{ notes: { path: string }[] }>('note_neighborhood', { note: path })
    expect(notes.map((note) => note.path).toSorted()).toEqual(linking)
    const moved = await call<{ rewritten: string[] }>('move_note', {
      from: path,
      to: 'People/X.md',
    })
    expect(moved.rewritten.toSorted()).toEqual(linking)
  })

  it('are found where they are the first words of a note without properties', async () => {
    await seed({ 'Atlas.md': '# Atlas\n', 'Log.md': '[[Atlas]] went well.\n' })
    expect(await follow('Atlas')).toEqual([['Log.md', 'linked in the text']])
  })

  it('reach a note by a title or an alias in other capitals', async () => {
    await seed({
      'a.md': '# Èlia\n',
      'b.md': '---\naliases: [Òtto]\n---\n# B\n',
      'Trip.md': '# Trip\n\n[[èlia]] and [[òtto]].\n',
    })
    expect((await follow('Trip')).map(([path]) => path).toSorted()).toEqual(['a.md', 'b.md'])
    expect((await follow('b.md')).map(([path]) => path)).toEqual(['Trip.md'])
    expect(await call('read_note', { note: 'èlia' })).toMatchObject({ path: 'a.md' })
  })

  it('reach the one note of that name behind many that only have the word', async () => {
    await seed({
      ...Object.fromEntries(
        Array.from({ length: 210 }, (_, index) => [`Log/${index} Èra.md`, `# Èra ${index}\n`]),
      ),
      'Places/Èra.md': '# Town\n',
      'Zoo.md': '# Èra\n',
      'Trip.md': '# Trip\n\n[[èra]]\n',
    })
    expect((await follow('Trip')).map(([path]) => path)).toEqual(['Zoo.md'])
    expect((await follow('Places/Èra.md')).map(([path]) => path)).toEqual([])
    expect(await call('read_note', { note: 'èra' })).toMatchObject({ path: 'Zoo.md' })
  })

  it('mark as replaced the one note that `supersedes` reaches', async () => {
    await seed({
      'A/Plan.md': '# Plan\n',
      'B/Plan.md': '# Plan\n',
      'Money/budget-25.md': '# Budget draft\n',
      'New.md': '---\nsupersedes: ["[[Plan]]", "[[Money/budget-25]]"]\n---\n# New\n',
      'Team.md': '# Team\n\n[[A/Plan]], [[B/Plan]], [[Budget draft]]\n',
    })
    expect((await follow('Team')).map(([path]) => path)).toEqual(['B/Plan.md'])
  })

  it('count in the text of a note whose properties hold them too', async () => {
    await seed({
      'Ada.md': '# Ada\n',
      'Log.md': '---\nup: "[[Ada]]"\n---\n# Log\n\nSee [[Ada]].\n',
      'Page.md': '---\nup: "[[Ada]]"\n---\n# Page\n',
    })
    expect(await follow('Ada')).toEqual([['Log.md', 'linked in the text']])
  })
})

describe('note_neighborhood', () => {
  it('finds an old relation behind many newer links, and says when it leaves some out', async () => {
    await seed({
      'Atlas.md': '# Atlas\n',
      'Call.md': '---\nproject: "[[Atlas]]"\n---\n# Call\n',
      ...Object.fromEntries(
        Array.from({ length: 105 }, (_, index) => [`Log ${index}.md`, 'On [[Atlas]]\n']),
      ),
    })
    const some = await call('note_neighborhood', { note: 'Atlas', limit: 100 })
    expect(some).toMatchObject({ truncated: true })
    const project = await call('note_neighborhood', { note: 'Atlas', relation: 'project' })
    expect(project).toMatchObject({ truncated: false, notes: [{ path: 'Call.md' }] })
  })

  it('lists every linked note with its relations, both ways, or one relation alone', async () => {
    await seed({
      'Ada.md': '# Ada\n\nLeads [[Atlas]].\n',
      'Call.md': '---\ntags: [type/meeting]\nproject: "[[Atlas]]"\n---\n# Call\n',
      'Atlas.md': '---\nowner: "[[Ada]]"\n---\n# Atlas\n',
    })
    const all = await call('note_neighborhood', { note: 'Atlas' })
    expect(all).toMatchObject({
      path: 'Atlas.md',
      truncated: false,
      notes: [
        { path: 'Call.md', type: 'meeting', links: [{ way: 'in', relation: 'project' }] },
        {
          path: 'Ada.md',
          type: null,
          links: [
            { way: 'out', relation: 'owner' },
            { way: 'in', relation: null },
          ],
        },
      ],
    })
    expect(await call('note_neighborhood', { note: 'Atlas', relation: 'Project' })).toMatchObject({
      notes: [{ path: 'Call.md' }],
    })
  })
})

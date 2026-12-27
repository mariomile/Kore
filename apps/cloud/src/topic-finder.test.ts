import { topicWords } from '@kore/core/cyber-brain/topic'
import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'

const EPISODES = 'System/memory/episodes'
const DECISIONS = 'System/memory/decisions'

let store: NoteStore
let database: D1Database
let sqlite: ReturnType<typeof fakeD1>['sqlite']

beforeEach(async () => {
  ;({ binding: database, sqlite } = fakeD1())
  store = new NoteStore(database)
  await store.ensureSchema()
})

async function write(notes: Readonly<Record<string, string>>): Promise<void> {
  await store.writeMany(
    Object.entries(notes).map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
}

function fact(text: string): string {
  return `- ${text} [source: chat; since: 2026-01-01]`
}

function several(count: number, note: (at: string) => [string, string]): Record<string, string> {
  return Object.fromEntries(
    Array.from({ length: count }, (_, index) => note(String(index + 1).padStart(2, '0'))),
  )
}

async function related(topic: string) {
  return await store.topics.related(topicWords(topic), 'System', EPISODES)
}

async function factPaths(topic: string): Promise<string[]> {
  const { notes } = await store.topics.facts(topicWords(topic), 'System')
  return notes.map(({ path }) => path)
}

function pathsOf(notes: readonly { readonly path: string }[]): string[] {
  return notes.map(({ path }) => path)
}

describe('episodes on a topic', () => {
  it('are the newest of those with most of its words', async () => {
    await write({
      ...several(12, (at) => [`${EPISODES}/2026-01-${at}.md`, '# Oven repair\n']),
      [`${EPISODES}/2026-02-01.md`]: '# Oven\n',
      [`${EPISODES}/2026-02-02.md`]: '# Repair of the red oven\n',
      'Notes/Oven repair.md': '# Oven repair\n',
    })
    const { episodes } = await related('oven repair red')
    expect(pathsOf(episodes).slice(0, 3)).toEqual([
      `${EPISODES}/2026-02-02.md`,
      `${EPISODES}/2026-01-12.md`,
      `${EPISODES}/2026-01-11.md`,
    ])
    expect(episodes[0]!.text).toBe('# Repair of the red oven\n')
  })
})

describe('the usual keys of a frontmatter', () => {
  it('are no words of the notes that have them', async () => {
    const head = '---\ntype: episode\nagent: Ada\nstatus: accepted\n---\n'
    await write({
      ...several(20, (at) => [`${EPISODES}/2026-02-${at}.md`, `${head}# Bread\n`]),
      ...several(80, (at) => [`${DECISIONS}/2026-02-${at}.md`, `${head}# Bread\n`]),
      ...several(20, (at) => [`Notes/${at}.md`, `${head}# Bread\n`]),
      [`${EPISODES}/2026-01-01.md`]: `${head}# A voice agent\n`,
      [`${DECISIONS}/2026-01-01.md`]: `${head}# A voice agent\n`,
      'Notes/Voice agent.md': `${head}# Voice\n`,
    })
    const { episodes, decisions, notes } = await related('agent')
    expect(pathsOf(episodes)).toEqual([`${EPISODES}/2026-01-01.md`])
    expect(pathsOf(decisions)).toEqual([`${DECISIONS}/2026-01-01.md`])
    expect(pathsOf(notes)).toEqual(['Notes/Voice agent.md'])
  })
})

describe('decisions on a topic', () => {
  it('count for their name and title, not for what they were weighed against', async () => {
    const long = 'Some reason. '.repeat(100)
    await write({
      [`${DECISIONS}/2026-01-01-oven.md`]: `---\nstatus: accepted\n---\n# Electric\n\n${long}`,
      [`${DECISIONS}/2026-01-02-bread.md`]: '---\nstatus: accepted\n---\n# Ovens for bread\n',
      [`${DECISIONS}/2026-01-03-van.md`]: '# A van\n\nInstead of an oven.\n',
      'Notes/Oven.md': '# Oven\n',
    })
    const { decisions } = await related('oven')
    expect(pathsOf(decisions)).toEqual([
      `${DECISIONS}/2026-01-02-bread.md`,
      `${DECISIONS}/2026-01-01-oven.md`,
    ])
    expect(decisions[1]!.text).toContain('# Electric\n')
    expect(decisions[1]!.text.length).toBeLessThan(500)
  })

  it('are found by their file name, also when it repeats the name of a folder they are in', async () => {
    await write({
      ...several(70, (at) => [`${DECISIONS}/2026-02-${at}-van.md`, '# A van\n']),
      [`${DECISIONS}/2026-01-01-memory-kit.md`]: '# The kit\n',
      [`${DECISIONS}/2026-01-02-kit.md`]: '# The kit\n',
    })
    expect(pathsOf((await related('memory')).decisions)).toEqual([
      `${DECISIONS}/2026-01-01-memory-kit.md`,
    ])
    expect(pathsOf((await related('memory kit')).decisions)).toEqual([
      `${DECISIONS}/2026-01-01-memory-kit.md`,
    ])
  })

  it('are found so in a memory with any name', async () => {
    for (const [system, topic] of [
      ['Mémoire', 'mémoire'],
      ['Mémoire à côté'.normalize('NFD'), 'mémoire'],
      ['Система', 'система'],
      ['🧠 Kopfgedächtnisverwaltungszentrale', 'kopfgedächtnisverwaltungszentrale'],
    ] as const) {
      const folder = `${system}/memory/decisions`
      await write({
        [`${folder}/2026-01-01-${topic}.md`]: '# The kit\n',
        [`${folder}/2026-01-02-van.md`]: '# A van\n',
      })
      const { decisions } = await store.topics.related(topicWords(topic), system, EPISODES)
      expect(pathsOf(decisions)).toEqual([`${folder}/2026-01-01-${topic}.md`])
    }
  })

  it('are looked for with a long topic in a memory named with all its words', async () => {
    const words =
      'red oven bread price team rome launch visit menu paper garden window market bridge river stone'
    const folder = `${words}/memory/decisions`
    await write({ [`${folder}/${words}.md`]: '# The kit\n', [`${folder}/van.md`]: '# A van\n' })
    const { decisions } = await store.topics.related(topicWords(words), words, EPISODES)
    expect(pathsOf(decisions)).toEqual([`${folder}/${words}.md`])
  })
})

describe('the newest on a topic', () => {
  it('is found among hundreds that are closer to its words', async () => {
    await write({
      ...several(400, (at) => [`${EPISODES}/2025-${at.padStart(4, '0')}.md`, '# Oven\n']),
      [`${EPISODES}/2026-01-01.md`]: `# Bread\n\n${'Long text. '.repeat(200)}About the oven.\n`,
    })
    const { episodes } = await related('oven')
    expect(episodes[0]!.path).toBe(`${EPISODES}/2026-01-01.md`)
  })

  it('is found however many other notes hold its words', async () => {
    await write({
      ...several(2300, (at) => [`Clips/${at}.md`, '# Oven\n']),
      [`${EPISODES}/2026-01-01.md`]: '# Bread\n\nLong text about the bread and the oven.\n',
    })
    expect(pathsOf((await related('oven')).episodes)).toEqual([`${EPISODES}/2026-01-01.md`])
  })
})

describe('notes on a topic', () => {
  it('count for what a usual key says, and for a folder named like the memory', async () => {
    const head = (text: string) =>
      `---\nType: note\ntags: []\ndescription: ${text}\nagent: ada\n---\n`
    await write({
      'Notes/Ada.md': `${head('Voice agent for clinics')}# Ada\n`,
      'Notes/Bo.md': `${head('A voice')}# Bo\n`,
      'Notes/Cy.md': '# Voice\n',
      'System design/Cache.md': '# Cache\n',
      'System/skills/Cache.md': '# Cache\n',
    })
    expect((await related('voice agent')).notes).toEqual([
      expect.objectContaining({ path: 'Notes/Ada.md', partial: false }),
    ])
    expect((await related('system design')).notes).toMatchObject([
      { path: 'System design/Cache.md', partial: false },
    ])
    await store.write({
      path: 'Notes/Bo.md',
      source: `${head('A travel agent')}# Bo\n`,
      baseVersion: 1,
    })
    expect(pathsOf((await related('travel agent')).notes)).toEqual(['Notes/Bo.md'])
  })

  it('leave out the memory, dailies and templates, and put those named after it first', async () => {
    await write({
      'Kitchen/Oven.md': '# Oven\n',
      'Kitchen/Bread.md': '# Bread\n\nOut of the oven.\n',
      'templates/Oven.md': '# Oven\n',
      'daily/2026-01-01.md': 'The oven broke.\n',
      'System/identity/NOW.md': 'Oven\n',
      'System/runs/2026-01.md': 'Oven\n',
    })
    const { notes } = await related('oven')
    expect(pathsOf(notes)).toEqual(['Kitchen/Oven.md', 'Kitchen/Bread.md'])
    expect(notes[0]).toMatchObject({ partial: false })
  })

  it('with only some words show when few hold them all', async () => {
    await write({ 'a.md': 'red oven repair\n', 'b.md': 'oven repair\n', 'c.md': 'oven\n' })
    expect((await related('red oven repair')).notes).toMatchObject([
      { path: 'a.md', partial: false },
      { path: 'b.md', partial: true },
    ])
    await write({ 'd.md': 'red oven repair\n', 'e.md': 'red oven repair\n' })
    expect(pathsOf((await related('red oven repair')).notes)).not.toContain('b.md')
  })
})

describe('a deleted note', () => {
  it('takes no place of a live one, until it is back', async () => {
    const live = 'Clients/A name with many more words than the others.md'
    const gone = several(2100, (at) => [`Clients/${at}.md`, '# Van\n'])
    await write({ ...gone, [live]: '# Van\n' })
    await store.writeMany(Object.keys(gone).map((path) => ({ path, source: null, baseVersion: 1 })))
    expect(pathsOf((await related('clients')).notes)).toEqual([live])
    await write({ 'Clients/01.md': '# Van\n' })
    expect(pathsOf((await related('clients')).notes)).toContain('Clients/01.md')
  })
})

describe('facts on a topic', () => {
  it('come from notes with facts alone, however many others hold the words', async () => {
    await write({
      ...several(150, (at) => [`Clips/${at}.md`, '# Oven\n\nAll about the oven.\n']),
      'Kitchen/Bread.md': `# Bread\n\nLong text.\n\n${fact('The oven is red')}\n`,
    })
    const { notes, hasMore } = await store.topics.facts(topicWords('oven'), 'System')
    expect(notes).toMatchObject([{ path: 'Kitchen/Bread.md', text: fact('The oven is red') }])
    expect(hasMore).toBe(false)
  })

  it('come as they were written, whatever a line holds', async () => {
    const lines = [
      'a "quoted" one',
      String.raw`C:\new\table`,
      'tab\there',
      'città 🍞',
      'a\\',
      '","',
    ]
    const facts = lines.map((line) => fact(`oven ${line}`))
    await write({ 'a.md': ['# Oven', '', ...facts, '', 'End.'].join('\r\n') })
    const { notes } = await store.topics.facts(topicWords('oven'), 'System')
    expect(notes[0]!.text.split('\n')).toEqual(facts)
  })

  it('are those of a folder named after it too, but not of the memory for its own name', async () => {
    await write({
      'Clients/Forno Rossi/Prices.md': fact('Four euro'),
      'Clients/Forno-Bianchi.md': fact('Five euro'),
      'Clients/Fornostar.md': fact('Six euro'),
      'System/identity/USER.md': fact('Likes tea'),
      'System/archive/Forno.md': fact('Forno closed'),
    })
    expect(await factPaths('forno rossi')).toEqual([
      'Clients/Forno Rossi/Prices.md',
      'Clients/Forno-Bianchi.md',
    ])
    expect(await factPaths('system')).toEqual([])
    expect(await factPaths('identity')).toEqual(['System/identity/USER.md'])
    await write({
      'System design/Cache.md': fact('Four caches'),
      'System/identity/System prompt.md': fact('Speaks Italian'),
    })
    expect(await factPaths('system')).toEqual([
      'System design/Cache.md',
      'System/identity/System prompt.md',
    ])
  })

  it('are found by a folder with accents, however its name is written on the disk', async () => {
    const folder = 'Università Nuova'
    await write({
      [`${folder}/Rooms.md`]: fact('Four rooms'),
      [`Old/${folder.normalize('NFD')}/Rooms.md`]: fact('Three rooms'),
    })
    expect(await factPaths('universita nuova')).toHaveLength(2)
    expect(await factPaths('Università')).toHaveLength(2)
  })

  it('are found in any script', async () => {
    await write({ 'a.md': fact('Печь красная'), 'b.md': fact('오븐 빨간색') })
    expect(await factPaths('печь')).toEqual(['a.md'])
    expect(await factPaths('오븐')).toEqual(['b.md'])
  })

  it.each([
    ['Études/Mars.md', 'etude'],
    ['Печь/Цена.md', 'печь'],
    ['Client–Verdi/Prezzi.md', 'verdi'],
    ['🍞Bakery/Prices.md', 'bakery'],
  ])('are found by the folder of %s, whatever is in its name', async (path, topic) => {
    await write({ [path]: fact('Four euro') })
    expect(await factPaths(topic)).toEqual([path])
  })

  it('are found by what they say and said, not by their source', async () => {
    await write({
      'a.md': '- Price: 5 [source: chat; since: 2026-01-01; was: Price on request]\n',
      'b.md': '- See https://example.com/pesto [source: chat]\n',
    })
    expect(await factPaths('request')).toEqual(['a.md'])
    expect(await factPaths('pesto')).toEqual(['b.md'])
    expect(await factPaths('chat')).toEqual([])
  })

  it('are left out of a note whose lines D1 could not hold while it takes them apart', async () => {
    const heavy = String.raw`\\`.repeat(200_000)
    await write({
      'a.md': `${fact('oven')}\n${heavy}`,
      'b.md': `${fact('oven')}\n${'\n'.repeat(300_000)}`,
    })
    expect(await factPaths('oven')).toEqual(['b.md'])
  })

  it('stop at what a Worker has the time to read', async () => {
    const long = fact(`The oven ${'is red and '.repeat(3000)}`)
    await write(several(4, (at) => [`${at}.md`, long]))
    const { notes, hasMore } = await store.topics.facts(topicWords('oven'), 'System')
    expect(notes).toHaveLength(2)
    expect(hasMore).toBe(true)
  })

  it('follow their note as it changes and goes, and come from notes stored before their index', async () => {
    const check = () =>
      sqlite.prepare(`INSERT INTO notes_facts(notes_facts) VALUES ('integrity-check')`).run()
    await write({ 'a.md': fact('Red oven'), 'b.md': fact('Blue oven'), 'c.md': 'Old oven\n' })
    await store.write({ path: 'a.md', source: fact('Red kettle'), baseVersion: 1 })
    await store.write({ path: 'c.md', source: fact('Green oven'), baseVersion: 1 })
    expect(await factPaths('oven')).toEqual(['c.md', 'b.md'])
    await store.write({ path: 'b.md', source: null, baseVersion: 1 })
    expect(await factPaths('oven')).toEqual(['c.md'])
    check()

    sqlite.exec(
      `DROP TABLE notes_facts; DELETE FROM counters WHERE name = 'notes_facts';
       DROP TRIGGER notes_facts_ai; DROP TRIGGER notes_facts_ad; DROP TRIGGER notes_facts_au;
       DROP TABLE notes_about; DELETE FROM counters WHERE name = 'notes_about';
       DROP TRIGGER notes_about_ai; DROP TRIGGER notes_about_ad; DROP TRIGGER notes_about_au;`,
    )
    for (const _start of ['first', 'second']) {
      await new NoteStore(database).ensureSchema()
      expect(await factPaths('oven')).toEqual(['c.md'])
      expect(await factPaths('kettle')).toEqual(['a.md'])
      check()
      sqlite.prepare(`INSERT INTO notes_about(notes_about) VALUES ('integrity-check')`).run()
    }
  })

  it('are none without words, and take a word as text, never as a query', async () => {
    await write({ 'a.md': fact('The oven is red') })
    expect(await factPaths('  ')).toEqual([])
    expect(await factPaths('"oven* NOT (')).toEqual(['a.md'])
  })
})

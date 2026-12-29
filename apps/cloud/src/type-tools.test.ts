import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { DEFAULT_VAULT_LAYOUT, setVaultLayout } from '@kore/core/graph/vault-layout'
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import { z } from 'zod'
import { kept } from './cache'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

/** An invented vault: its types, a list of the names they had before, and a few notes. */
const VAULT: Readonly<Record<string, string>> = {
  'tags/recipe.md': `---
kore: tag
aliases: [dish]
folder: Kitchen
template: templates/recipe.md
properties:
  - { key: course, name: Course, type: select, options: [Starter, Main, Dessert] }
  - { key: cook, name: Cook, type: person }
  - { key: pairs, name: Goes with, type: relations, target: recipe }
  - { key: serves, name: Serves, type: number, default: 4 }
  - { key: tried, name: Tried, type: date }
---
# Recipe

A dish to cook again.
`,
  'tags/person.md':
    '---\nkore: tag\nproperties:\n  - { key: mail, name: Mail, type: email }\n---\n',
  'tags/cook.md': '---\nkore: tag\nextends: [person]\nproperties: []\n---\n',
  'templates/recipe.md': '## Ingredients\n\n## Method for {{title}}\n',
  'System/type-registry.md': '# Old names\n\nEvery recipe is tagged `type/recipe`.\n',
  'People/Ada Rossi.md': '---\ntags: [Cook]\n---\n# Ada Rossi\n',
  'People/Bo Lind.md': '---\ntags: [Person]\naliases: [Bo]\n---\n# Bo Lind\n',
  'Friends/Bo Lind.md': '---\ntags: [Person]\n---\n# Bo Lind\n',
  'Kitchen/Focaccia.md': '---\ntags: [Recipe]\ncourse: Starter\n---\n# Focaccia\n',
  'Places/Genoa.md': '# Genoa\n',
}

const FAILURE = z.looseObject({
  code: z.string(),
  issues: z
    .array(z.looseObject({ field: z.string(), alternatives: z.array(z.string()).optional() }))
    .optional(),
})
const ANSWER = z.looseObject({
  path: z.string().optional(),
  schema_revision: z.string().optional(),
  warnings: z.array(z.looseObject({ field: z.string(), problem: z.string() })).optional(),
})

let store: NoteStore
let database: D1Database

beforeEach(async () => {
  database = fakeD1().binding
  store = new NoteStore(database)
  await store.ensureSchema()
  setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, newNoteFolder: 'Inbox', noteFileNames: 'title' })
  await write(VAULT)
})

afterEach(() => {
  setVaultLayout(DEFAULT_VAULT_LAYOUT)
})

async function write(notes: Readonly<Record<string, string>>): Promise<void> {
  for (const [path, source] of Object.entries(notes)) {
    const version = (await store.get(path))?.version ?? 0
    await store.write({ path, source, baseVersion: version })
  }
}

async function call(name: string, args: Record<string, unknown>) {
  const result = await callTool(store, name, args)
  expect(result.isError, result.content[0]?.text).toBeUndefined()
  return ANSWER.parse(JSON.parse(result.content[0]?.text ?? ''))
}

async function refused(name: string, args: Record<string, unknown>) {
  const before = await store.changes(0, 1000)
  const result = await callTool(store, name, args)
  expect(result.isError).toBe(true)
  expect((await store.changes(0, 1000)).changes).toEqual(before.changes)
  return FAILURE.parse(JSON.parse(result.content[0]?.text.split('\n').at(-1) ?? ''))
}

async function source(path: string): Promise<string> {
  return (await store.get(path))?.source ?? ''
}

describe('list_types and get_type_schema', () => {
  it('names each type as the vault spells it, and says what it is for', async () => {
    expect(await call('list_types', {})).toMatchObject({
      types: [
        { name: 'Cook', path: 'tags/cook.md' },
        { name: 'Person' },
        {
          name: 'Recipe',
          description: 'A dish to cook again.',
          aliases: ['dish'],
        },
      ],
    })
  })

  it('says what each field takes, and what its links must lead to', async () => {
    expect(await call('get_type_schema', { type: 'dish' })).toMatchObject({
      name: 'Recipe',
      folder: 'Kitchen',
      fields: [
        {
          key: 'course',
          label: 'Course',
          takes: 'one of `options`',
          options: ['Starter', 'Main', 'Dessert'],
        },
        { key: 'cook', type: 'person', target: 'Person' },
        { key: 'pairs', target: 'Recipe', takes: 'a list of links, ["[[Note]]"]' },
        { key: 'serves', default: 4 },
        { key: 'tried', takes: 'a date, YYYY-MM-DD' },
      ],
    })
  })

  it('refuses a type the vault does not have, and says which it has', async () => {
    expect(await refused('get_type_schema', { type: 'type/recipe' })).toMatchObject({
      code: 'UNKNOWN_TYPE',
      types: ['Cook', 'Person', 'Recipe'],
      suggestion: 'Recipe',
    })
  })
})

describe('create_note with a type', () => {
  it('writes tags and properties in the frontmatter, in the folder of the type', async () => {
    const { schema_revision } = await call('get_type_schema', { type: 'Recipe' })
    const created = await call('create_note', {
      title: 'Pesto: the green one',
      type: 'dish',
      schema_revision,
      tags: ['liguria', '#Recipe'],
      properties: {
        course: 'Main',
        cook: '[[Ada Rossi]]',
        pairs: ['[[Focaccia]]'],
        note: 'a: b\né',
      },
      body: '# Pesto: the green one\n\nPound the basil.',
    })
    expect(created).toMatchObject({ tags: ['Recipe', 'liguria'], outcome: 'applied' })
    expect(created.warnings).toEqual([
      { field: 'note', problem: 'not a field of Recipe: kept as written' },
    ])
    const text = await source(created.path ?? '')
    expect(created.path?.startsWith('Kitchen/')).toBe(true)
    expect(parseFrontmatter(splitFrontmatter(text).raw).data).toMatchObject({
      tags: ['Recipe', 'liguria'],
      course: 'Main',
      cook: '[[Ada Rossi]]',
      pairs: ['[[Focaccia]]'],
      serves: 4,
      note: 'a: b\né',
    })
    expect(splitFrontmatter(text).body).toBe('# Pesto: the green one\n\nPound the basil.\n')
  })

  it('starts from the template of the type when it gets no body', async () => {
    const { path } = await call('create_note', { title: 'Farinata', type: 'recipe' })
    expect(await source(path ?? '')).toContain(
      '# Farinata\n\n## Ingredients\n\n## Method for Farinata\n',
    )
  })

  it.each(['type/recipe', 'Soup'])('refuses %s as a type and makes none', async (type) => {
    expect(await refused('create_note', { title: 'Minestrone', type })).toMatchObject({
      code: 'UNKNOWN_TYPE',
    })
  })

  it('refuses the old name of a type among the tags, whatever the old registry says', async () => {
    expect(
      await refused('create_note', { title: 'Minestrone', tags: ['type/recipe'] }),
    ).toMatchObject({ code: 'VALIDATION', issues: [{ field: 'tags', alternatives: ['Recipe'] }] })
  })

  it('leaves a tag that is only an alias of a type as it is, and the note without a type', async () => {
    const created = await call('create_note', { title: 'Minestrone', tags: ['dish'] })
    expect(created).toMatchObject({ tags: ['dish'], warnings: [{ field: 'type' }] })
  })

  it('refuses every value that does not fit, field by field', async () => {
    const { code, issues } = await refused('create_note', {
      title: 'Minestrone',
      type: 'Recipe',
      properties: {
        course: 'main',
        cook: '[[Genoa]]',
        pairs: '[[Focaccia]]',
        serves: 'four',
        tried: '27/12/2026',
      },
    })
    expect(code).toBe('VALIDATION')
    expect(issues?.map(({ field }) => field).sort()).toEqual([
      'cook',
      'course',
      'pairs',
      'serves',
      'tried',
    ])
    expect(issues?.find(({ field }) => field === 'course')?.alternatives).toEqual(['Main'])
  })

  it('refuses a link that may mean two notes, and takes one by its path', async () => {
    const note = { title: 'Smørrebrød', type: 'Recipe' }
    const { issues } = await refused('create_note', {
      ...note,
      properties: { cook: '[[Bo Lind]]' },
    })
    expect(issues?.[0]?.alternatives).toEqual(['[[Friends/Bo Lind]]', '[[People/Bo Lind]]'])
    await call('create_note', { ...note, properties: { cook: '[[People/Bo Lind]]' } })
  })

  it('writes links to notes that are not there, and says so once for each field', async () => {
    const { warnings } = await call('create_note', {
      title: 'Risotto',
      type: 'Recipe',
      properties: { cook: '[[Cy Unknown]]', pairs: ['[[Wine]]', '[[Focaccia]]', '[[Bread]]'] },
    })
    expect(warnings).toEqual([
      { field: 'cook', problem: expect.stringContaining('[[Cy Unknown]]') },
      { field: 'pairs', problem: expect.stringContaining('[[Wine]], [[Bread]]') },
    ])
  })

  it('takes the link it proposes for a note at the root of the vault', async () => {
    await write({ 'Bo Lind.md': '---\ntags: [Person]\n---\n# Bo Lind\n' })
    const note = { title: 'Farro', type: 'Recipe' }
    const properties = { cook: '[[Bo Lind]]' }
    const { issues } = await refused('create_note', { ...note, properties })
    expect(issues?.[0]?.alternatives).toContain('[[/Bo Lind]]')
    await call('create_note', { ...note, properties: { cook: '[[/Bo Lind]]' } })
  })

  it('counts a type the text gives in a line of tags, not one it only mentions', async () => {
    await write({
      'People/Di Verdi.md': '# Di Verdi\n\n#person\n',
      'Log/Lunch.md': '# Lunch\n\nMet a #person who cooks.\n',
    })
    const note = { title: 'Orzotto', type: 'Recipe' }
    const { issues } = await refused('create_note', { ...note, properties: { cook: '[[Lunch]]' } })
    expect(issues?.map(({ field }) => field)).toEqual(['cook'])
    await call('create_note', { ...note, properties: { cook: '[[Di Verdi]]' } })
  })

  it('refuses a schema that changed since it was read, and hands over the new one', async () => {
    const { schema_revision } = await call('get_type_schema', { type: 'Recipe' })
    await write({ 'tags/recipe.md': VAULT['tags/recipe.md']?.replace('Dessert', 'Sweet') ?? '' })
    const { code, ...details } = await refused('create_note', {
      title: 'Tiramisu',
      type: 'Recipe',
      schema_revision,
    })
    expect(code).toBe('SCHEMA_CHANGED')
    expect(details).toMatchObject({
      schema: {
        schema_revision: expect.any(String),
        fields: [{ options: ['Starter', 'Main', 'Sweet'] }, {}, {}, {}, {}],
      },
    })
  })

  it('checks again when a type changes between the check and the write', async () => {
    const commit = store.commit.bind(store)
    let isFirst = true
    store.commit = async (request) => {
      if (isFirst) {
        isFirst = false
        await write({
          'tags/recipe.md': VAULT['tags/recipe.md']?.replace('Dessert', 'Sweet') ?? '',
        })
      }
      return await commit(request)
    }
    const result = await callTool(store, 'create_note', {
      title: 'Tiramisu',
      type: 'Recipe',
      properties: { course: 'Dessert' },
    })
    expect(result.content[0]?.text).toContain('one of: Starter, Main, Sweet')
    expect(await store.byTitle('Tiramisu')).toBeNull()
  })

  it('checks again when the type a link leads to changes in the meantime', async () => {
    const commit = store.commit.bind(store)
    let isFirst = true
    store.commit = async (request) => {
      if (isFirst) {
        isFirst = false
        await write({ 'tags/cook.md': '---\nkore: tag\nproperties: []\n---\n' })
      }
      return await commit(request)
    }
    const result = await callTool(store, 'create_note', {
      title: 'Tiramisu',
      type: 'Recipe',
      properties: { cook: '[[Ada Rossi]]' },
    })
    expect(result.content[0]?.text).toContain('not of the type Person')
    expect(await store.byTitle('Tiramisu')).toBeNull()
  })

  it('takes the next free file name when the first is taken', async () => {
    await write({ 'Kitchen/Pesto.md': '# Green sauce\n' })
    const { path } = await call('create_note', { title: 'Pesto?', type: 'Recipe' })
    expect(path).toBe('Kitchen/Pesto 2.md')
  })

  it('writes the title once when the template brings a title of its own', async () => {
    await write({ 'templates/recipe.md': '# A recipe: {{title}}\n\n## Method\n' })
    const { path } = await call('create_note', { title: 'Farinata', type: 'Recipe' })
    expect(splitFrontmatter(await source(path ?? '')).body).toBe('# Farinata\n\n## Method\n')
  })

  it('says when a note is of two types', async () => {
    const { warnings } = await call('create_note', { title: 'Ada', tags: ['recipe', 'person'] })
    expect(warnings).toEqual([
      { field: 'tags', problem: 'the note is of several types: Recipe, Person' },
    ])
  })

  it('writes a note without a type, and says that it has none', async () => {
    const created = await call('create_note', { title: 'Loose idea', body: 'Later.' })
    expect(created).toMatchObject({ path: 'Inbox/Loose idea.md', tags: [] })
    expect(created.warnings?.map(({ field }) => field)).toEqual(['type'])
  })

  it('refuses a body with another title, or with its own frontmatter', async () => {
    await refused('create_note', { title: 'Ragu', body: '# Another\n\nText' })
    await refused('create_note', { title: 'Ragu', body: '---\ntags: [Recipe]\n---\nText' })
    await refused('create_note', { title: 'Ragu', body: 'Text\n\n#type/recipe #drink' })
    await refused('create_note', { title: 'Ragu', properties: { title: 'Another' } })
    await call('create_note', { title: 'Ragu', body: '---\n\nText\n\n---\n' })
  })
})

describe('set_properties on a typed note', () => {
  it('holds new values against the type, and leaves the rest of the note alone', async () => {
    const path = 'Kitchen/Focaccia.md'
    await refused('set_properties', { note: path, set: { course: 'Brunch' } })
    await call('set_properties', { note: path, set: { course: 'Main', cook: '[[Ada Rossi]]' } })
    expect(await source(path)).toBe(
      '---\ntags: [Recipe]\ncourse: Main\ncook: "[[Ada Rossi]]"\n---\n# Focaccia\n',
    )
  })

  it('gives a note its type by its name here, checked with the values of the same call', async () => {
    await refused('set_properties', { note: 'Genoa', set: { tags: ['recipe'], course: 'Port' } })
    await call('set_properties', { note: 'Genoa', set: { tags: ['recipe'], course: 'Main' } })
    expect(await source('Places/Genoa.md')).toBe(
      '---\ntags:\n  - Recipe\ncourse: Main\nserves: 4\n---\n# Genoa\n',
    )
  })
})

describe('the tags a note already has', () => {
  it('stay with it when its tags are set again, whatever they look like', async () => {
    await write({ 'Kitchen/Old.md': '---\ntags: [type/recipe, 2024]\n---\n# Old\n' })
    const tags = ['type/recipe', '2024', 'summer']
    await call('set_properties', { note: 'Old', set: { tags } })
    await refused('set_properties', { note: 'Old', set: { tags: ['type/person'] } })
  })

  it('do not bring the starting values of their type when another type joins', async () => {
    const path = 'Kitchen/Focaccia.md'
    await call('set_properties', { note: path, set: { tags: ['Recipe', 'Person'] } })
    expect(await source(path)).not.toContain('serves')
  })

  it('bring no starting value a second time, nor one the call removes', async () => {
    const path = 'Kitchen/Focaccia.md'
    await call('set_properties', { note: path, set: { tags: ['Recipe', 'bread'] } })
    expect(await source(path)).not.toContain('serves')
    await call('set_properties', { note: 'Genoa', set: { tags: ['Recipe'] }, unset: ['serves'] })
    expect(await source('Places/Genoa.md')).not.toContain('serves')
  })
})

describe('the values a note already has', () => {
  it('stay when a list is sent again with one more', async () => {
    const path = 'Kitchen/Focaccia.md'
    const old = '---\ntags: [Recipe]\ncourse: Side\npairs: ["[[Genoa]]"]\nphone: 0551\n---\n'
    await write({ [path]: `${old}# Focaccia\n`, 'Kitchen/Pesto.md': '#recipe\n' })
    const pairs = ['[[Genoa]]', '[[Pesto]]']
    await call('set_properties', { note: path, set: { course: 'Side', pairs } })
    expect(await source(path)).toContain('- "[[Pesto]]"\nphone: 0551\n---')
    await refused('set_properties', { note: path, set: { pairs: ['[[Ada Rossi]]'] } })
  })
})

describe('the types kept between calls', () => {
  it('are read again when another Worker, or an older one, kept them in its own way', async () => {
    const names = async () => (await store.tags.types()).size
    expect(await names()).toBe(3)
    for (const value of ['{"stamp":"0.1","types":[{"key":1}]}', '[]', 'null']) {
      await database.prepare(`UPDATE cache SET value = ?1 WHERE name = 'types'`).bind(value).run()
      expect(await names()).toBe(3)
    }
  })

  it('are read again when they hold what this Worker does not know', async () => {
    await store.tags.types()
    const row = await kept(database, 'types')
    const other = (row?.value ?? '')
      .replaceAll('number', 'tomorrow')
      .replace(/"worker":"[^"]*"/, '"worker":"99.0.0"')
    await database.prepare(`UPDATE cache SET value = ?1 WHERE name = 'types'`).bind(other).run()
    expect((await store.tags.types()).size).toBe(3)
  })

  it('are not needed to read a note: a cache that takes no writes only costs time', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => undefined)
    await database.exec(
      `CREATE TRIGGER full BEFORE INSERT ON cache BEGIN SELECT RAISE(ABORT, 'full'); END`,
    )
    await call('read_note', { note: 'Focaccia' })
    expect((await store.tags.types()).size).toBe(3)
    expect(warn).toHaveBeenCalled()
    warn.mockRestore()
  })

  it('forget a definition that is deleted, and read only one that changed', async () => {
    await store.tags.types()
    const { version } = (await store.get('tags/cook.md'))!
    await store.write({ path: 'tags/cook.md', source: null, baseVersion: version })
    expect([...(await store.tags.types()).keys()]).toEqual(['person', 'recipe'])
    await write({ 'tags/wine.md': '---\nkore: tag\n---\n# Wine\n' })
    expect([...(await store.tags.types()).values()].map(({ name }) => name)).toEqual([
      'Person',
      'Recipe',
      'Wine',
    ])
  })
})

describe('dry_run', () => {
  it('shows a new note without writing it, and leaves its key free', async () => {
    const note = { title: 'Pesto', type: 'Recipe', body: 'Basil.', idempotency_key: 'k1' }
    const preview = await call('create_note', { ...note, dry_run: true })
    expect(preview).toMatchObject({
      outcome: 'preview',
      writes: [{ path: 'Kitchen/Pesto.md', change: 'create', revision: 0 }],
    })
    expect(await store.byTitle('Pesto')).toBeNull()
    expect(await call('create_note', note)).toMatchObject({ outcome: 'applied', revision: 1 })
  })

  it('shows the lines an edit would change', async () => {
    const args = { note: 'Genoa', markdown: 'By the sea.', dry_run: true }
    expect(await call('append_to_note', args)).toMatchObject({
      writes: [{ change: 'change', revision: 1, text: expect.stringContaining('+By the sea.') }],
    })
    expect(await source('Places/Genoa.md')).toBe('# Genoa\n')
  })
})

describe('resolve_relation_candidates', () => {
  it('finds the notes of the right type, namesakes told apart by path', async () => {
    const args = { type: 'Recipe', field: 'cook', query: 'Bo' }
    expect(await call('resolve_relation_candidates', args)).toMatchObject({
      target: 'Person',
      candidates: [
        { link: '[[People/Bo Lind]]', tags: ['Person'] },
        { link: '[[Friends/Bo Lind]]' },
      ],
    })
    const cook = { ...args, query: 'ada' }
    expect(await call('resolve_relation_candidates', cook)).toMatchObject({
      candidates: [{ link: '[[People/Ada Rossi]]', tags: ['Cook'] }],
    })
    const none = { ...args, query: 'Genoa' }
    expect(await call('resolve_relation_candidates', none)).toMatchObject({ candidates: [] })
  })
})

describe('check_notes', () => {
  it('tells defects from old forms, page by page, and writes nothing', async () => {
    await write({
      'Kitchen/Bad.md': '---\ntags: [Recipe]\ncourse: Brunch\ncook: "[[Bo Lind]]"\n---\n# Bad\n',
      'Kitchen/Broken.md': '---\ntags: [Recipe\n  x: : y\n---\n# Broken\n',
      'Kitchen/Old.md': '---\ntags: [type/recipe]\n---\n# Old\n',
      'Input/Raw.md': '---\ntags: [type/recipe]\n---\n# Raw\n',
      'Kitchen/Loose.md':
        '---\ntags: [Recipe]\ncourse: ""\npairs: "[[Focaccia]]"\ncook: "[[Someone private]]"\n---\n# Loose\n',
      'Log/Lunch.md': '# Lunch\n\nOur best #recipe so far.\n',
    })
    const report = z.object({
      checked: z.number(),
      findings: z.array(z.looseObject({ path: z.string(), kind: z.string(), field: z.string() })),
      untyped: z.array(z.string()),
      nextCursor: z.string().nullable(),
    })
    const found: string[] = []
    const untyped: string[] = []
    let cursor: string | null = ''
    while (cursor !== null) {
      const args = { limit: 3, skip: ['Input', 'System', 'templates'], cursor }
      const page: z.infer<typeof report> = report.parse(await call('check_notes', args))
      found.push(...page.findings.map(({ path, kind, field }) => `${kind} ${path} ${field}`))
      untyped.push(...page.untyped)
      cursor = page.nextCursor
    }
    expect(found.sort()).toEqual([
      'defect Kitchen/Bad.md cook',
      'defect Kitchen/Bad.md course',
      'defect Kitchen/Broken.md frontmatter',
      'old_form Kitchen/Old.md tags',
    ])
    expect(untyped).toEqual(['Log/Lunch.md', 'Places/Genoa.md'])
  })

  it('reads a note from Windows as any other', async () => {
    await write({
      'Kitchen/Pesto.md': '---\r\ntags: [Recipe]\r\ncourse: "Main"\r\n---\r\n# Pesto\r\n',
    })
    expect(await call('check_notes', { folder: 'Kitchen' })).toMatchObject({ findings: [] })
  })

  it('looks at every link of a note, however many', async () => {
    const links = Array.from({ length: 130 }, (_, index) => `[[Dish ${index}]]`)
    await write({
      'Kitchen/A long menu.md': `---\ntags: [Recipe]\npairs: ${JSON.stringify([...links, '[[Genoa]]'])}\n---\n# Menu\n`,
    })
    const report = await call('check_notes', { folder: 'Kitchen' })
    expect(report).toMatchObject({
      findings: [{ path: 'Kitchen/A long menu.md', field: 'pairs' }],
      nextCursor: 'Kitchen/A long menu.md',
    })
  })

  it('leaves templates out, and reads the tags in many texts', async () => {
    const people = Array.from({ length: 110 }, (_, index) => `Guest ${index}`)
    await write({
      'templates/person.md': '---\ntags: [Person]\nmail: "{{mail}}"\n---\n# A person\n',
      'Kitchen/Feast.md': `---\ntags: [Feast]\nguests: ${JSON.stringify(people.map((name) => `[[${name}]]`))}\n---\n`,
      'tags/feast.md':
        '---\nkore: tag\nproperties:\n  - { key: guests, name: Guests, type: relations, target: person }\n---\n',
    })
    await store.writeMany(
      people.map((name) => ({
        path: `People/${name}.md`,
        source: `# ${name}\n\n#person/friend\n`,
        baseVersion: 0,
      })),
    )
    expect(await call('check_notes', { limit: 100 })).toMatchObject({ findings: [] })
    const wanted = { type: 'Recipe', field: 'cook', query: 'A person', limit: 20 }
    const { candidates } = await call('resolve_relation_candidates', wanted)
    expect(JSON.stringify(candidates)).toContain('Guest')
    expect(JSON.stringify(candidates)).not.toContain('templates/')
  })
})

describe('an alias many notes link to', () => {
  it.each(['Cy', 'Òtto'])('still reaches the note that goes by %s', async (alias) => {
    await store.writeMany(
      Array.from({ length: 120 }, (_, index) => ({
        path: `Log/${index}.md`,
        source: `---\naliases: []\nmet: "[[${alias}]]"\n---\nText\n`,
        baseVersion: 0,
      })),
    )
    await write({
      'People/Cy Acme.md': `---\ntags: [Person]\naliases: [${alias}]\n---\n# Cy Acme\n`,
    })
    const { warnings } = await call('create_note', {
      title: 'Farro',
      type: 'Recipe',
      properties: { cook: `[[${alias}]]` },
    })
    expect(warnings).toBeUndefined()
  })
})

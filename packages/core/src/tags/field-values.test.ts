import { describe, expect, it } from 'vitest'
import {
  fieldIssue,
  linkIssue,
  linksIn,
  newValues,
  pathLink,
  readValues,
  tagItems,
  typingOf,
  undeclaredKeys,
  valueIssues,
} from './field-values'
import type { TagProperty } from './tag-type'
import { readTypeDefinition, typeDefinitions } from './type-contract'

const types = typeDefinitions(
  Object.entries({
    'tags/person.md': '---\nkore: tag\n---\n# Person\n',
    'tags/cook.md': '---\nkore: tag\nextends: person\n---\n',
    'tags/recipe.md': '---\nkore: tag\naliases: [dish]\n---\n# Recipe\n',
  }).flatMap(([path, source]) => readTypeDefinition({ path, source, version: 1 }) ?? []),
)

function field(type: TagProperty['type'], more: Partial<TagProperty> = {}): TagProperty {
  return { name: 'Field', key: 'field', type, ...more }
}

describe('fieldIssue', () => {
  it.each([
    [field('text'), 'Pasta: "fresh"\nè buona'],
    [field('number'), 2.5],
    [field('rating'), 5],
    [field('checkbox'), false],
    [field('date'), '2026-02-28'],
    [field('select', { options: ['Main'] }), 'Main'],
    [field('select', { options: ['2026'] }), 2026],
    [field('status'), 'Anything'],
    [field('multiselect', { options: ['a', 'b'] }), ['a', 'b']],
    [field('relation'), '[[Basil|the herb]]'],
    [field('relations'), ['[[Basil]]', '[[Oil]]']],
    [field('person'), '[[Ada]]'],
    [field('url'), 'https://example.com/a'],
    [field('email'), 'ada@example.com'],
    [field('phone'), 5550100],
    [field('text', { options: ['ignored here'] }), 'Free'],
  ])('takes a value the field holds: $0.type', (property, value) => {
    expect(fieldIssue(property, value)).toBeNull()
  })

  it.each([
    [field('text'), ['a']],
    [field('number'), '2'],
    [field('rating'), 6],
    [field('checkbox'), 'true'],
    [field('date'), '2026-02-31'],
    [field('date'), '28/02/2026'],
    [field('multiselect', { options: ['a'] }), ['a', 'c']],
    [field('relation'), 'Basil'],
    [field('relation'), '[[#Method]]'],
    [field('relation'), '[[https://example.com]]'],
    [field('relation'), ['[[Basil]]']],
    [field('relations'), '[[Basil]]'],
    [field('email'), 'ada'],
    [field('formula'), 3],
    [field('updated'), '2026-02-28'],
  ])('refuses one it does not: $0.type', (property, value) => {
    expect(fieldIssue(property, value)).toMatchObject({ field: 'field' })
  })

  it('names the options once, and the one a value misspells', () => {
    const course = field('select', { options: ['Starter', 'Main'] })
    expect(fieldIssue(course, 'main')?.alternatives).toEqual(['Main'])
    expect(fieldIssue(course, 'Dessert')).toEqual({
      field: 'field',
      problem: 'can\'t hold "Dessert"',
      expected: 'one of: Starter, Main',
    })
  })
})

describe('the values of a note', () => {
  const fields = new Map([
    ['tools', field('multiselect', { key: 'tools' })],
    ['cook', field('person', { key: 'cook' })],
    ['pairs', field('relations', { key: 'pairs', target: 'recipe' })],
  ])

  it('reads what is already there as the apps do: blanks hold nothing, one value is a list', () => {
    const properties = { tools: 'pan', cook: '', pairs: null, note: 'x' }
    expect(valueIssues(fields, properties).map(({ field: key }) => key)).toEqual(['tools', 'cook'])
    expect(readValues(fields, properties)).toEqual({ tools: ['pan'], note: 'x' })
  })

  it('leaves the keys Kore has for itself out of those no type declares', () => {
    expect(undeclaredKeys(fields, { cook: '[[Ada]]', aliases: ['x'], wine: 'red' })).toEqual([
      'wine',
    ])
  })

  it('judges a link by the notes it reaches', () => {
    const [cook, pairs] = linksIn(fields, { cook: '[[Ada|her]]', pairs: ['[[Pesto]]'] })
    const at = (path: string, ...tags: string[]) => ({ path, tags })
    expect(cook?.target).toBe('Ada')
    expect(linkIssue(types, cook!, [])).toBeNull()
    expect(linkIssue(types, cook!, [at('People/Ada.md', 'Cook')])).toBeNull()
    expect(linkIssue(types, pairs!, [at('Pesto.md', 'person')])?.problem).toContain('type Recipe')
    expect(
      linkIssue(types, cook!, [at('Ada.md', 'person'), at('Old/Ada.md', 'person')])?.alternatives,
    ).toEqual(['[[/Ada]]', '[[Old/Ada]]'])
    expect(linkIssue(types, cook!, [at('People/Ada.md', 'type/person')])).toBeNull()
  })
})

describe('pathLink', () => {
  it('keeps a file at the root apart from a title', () => {
    expect(pathLink('Ada.md')).toBe('[[/Ada]]')
    expect(pathLink('People/Ada.md')).toBe('[[People/Ada]]')
  })

  it('is a link a field takes, with a dot in the name too', () => {
    for (const path of ['People/Dr. Rossi.md', 'Plan v1.2.md', 'v1.2/Plan.md']) {
      expect(fieldIssue(field('relation'), pathLink(path))).toBeNull()
    }
  })
})

describe('newValues', () => {
  it('leaves out what the note holds already', () => {
    const held = { course: 'Old', pairs: ['[[A]]', '[[B]]'], cook: '[[C]]' }
    const given = { course: 'Old', pairs: ['[[A]]', '[[D]]'], cook: ['[[C]]', '[[E]]'], mail: 'x' }
    expect(newValues(given, held)).toEqual({ pairs: ['[[D]]'], cook: ['[[E]]'], mail: 'x' })
  })
})

describe('typingOf', () => {
  it('writes a type by its name here, and any other tag as it was given', () => {
    const { tags, types: found, issues } = typingOf(types, ['#RECIPE', 'recipe', 'dish', 'Summer'])
    expect(tags).toEqual(['Recipe', 'dish', 'Summer'])
    expect(found.map(({ key }) => key)).toEqual(['recipe'])
    expect(issues).toEqual([])
  })

  it('refuses an old type name and what is no tag, but not what the note already has', () => {
    const tags = ['type/x/recipe', '2024', 7]
    expect(typingOf(types, tags).issues).toMatchObject([
      { field: 'tags', alternatives: ['Recipe'] },
      { field: 'tags' },
      { field: 'tags' },
    ])
    expect(typingOf(types, ['type/recipe', '2024'], ['type/recipe', '2024']).issues).toEqual([])
  })

  it('reads the tags of a property written as one text', () => {
    expect(tagItems('a, b  c')).toEqual(['a', 'b', 'c'])
    expect(tagItems(null)).toEqual([])
  })
})

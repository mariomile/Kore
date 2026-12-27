import { describe, expect, it } from 'vitest'
import type { TagProperty } from './tag-type'
import {
  fieldsOf,
  isOfType,
  tagsOfType,
  leadingTypes,
  newBodyProblem,
  readTypeDefinition,
  requiredTarget,
  typeDefinitions,
  type TypeDefinitions,
  typeNamed,
  typeOfOldTag,
  typesAmong,
} from './type-contract'

const RECIPE = `---
kore: tag
aliases: [dish, food]
properties:
  - { name: Served, key: served, type: date }
  - { name: Course, key: course, type: select, options: [Starter, Main] }
---
# Recipe

Something
to cook.
`
const SOUP = `---
kore: tag
aliases: [food]
extends: recipe
properties:
  - { name: Thickness, key: thickness, type: number }
---
`

function vaultOf(notes: Readonly<Record<string, string>>): TypeDefinitions {
  return typeDefinitions(
    Object.entries(notes).flatMap(
      ([path, source]) => readTypeDefinition({ path, source, version: 1 }) ?? [],
    ),
  )
}

const types = vaultOf({
  'tags/soup.md': SOUP,
  'tags/recipe.md': RECIPE,
  'tags/about.md': '# About\n\nAn ordinary note.\n',
  'tags/place.md': '---\nkore: tag\n---\n',
})

function field(type: TagProperty['type'], more: Partial<TagProperty> = {}): TagProperty {
  return { name: 'Field', key: 'field', type, ...more }
}

describe('type definitions', () => {
  it('reads the name, description and other names a definition gives its type', () => {
    expect([...types.keys()]).toEqual(['place', 'recipe', 'soup'])
    expect(types.get('recipe')).toMatchObject({
      name: 'Recipe',
      path: 'tags/recipe.md',
      description: 'Something to cook.',
      aliases: ['dish', 'food'],
    })
    expect(types.get('soup')).toMatchObject({ name: 'soup', description: null })
  })

  it('gives a type the fields of those it builds on', () => {
    expect([...fieldsOf(typesAmong(types, ['soup'])).keys()]).toEqual([
      'served',
      'course',
      'thickness',
    ])
    expect(isOfType(types, 'Soup', 'recipe')).toBe(true)
    expect(isOfType(types, 'recipe/quick', 'Recipe')).toBe(true)
    expect(isOfType(types, 'recipe', 'soup')).toBe(false)
  })

  it('knows what the tag of every note of a type holds', () => {
    const tags = ['soup', 'Recipe', 'recipe/quick', 'type/dish', 'type/old/food', 'place', 'type/x']
    for (const target of types.keys()) {
      const parts = tagsOfType(types, target)
      const members = tags.filter((name) => isOfType(types, name, target))
      for (const tag of members) {
        const isHeld = parts.some((part) => `/${tag.toLowerCase()}/`.includes(`/${part}/`))
        expect(isHeld, `${tag} is a ${target}`).toBe(true)
      }
    }
    expect(tagsOfType(types, 'recipe')).toEqual(['recipe', 'soup', 'dish', 'food'])
  })

  it('tells two types from one that builds on the other', () => {
    const leading = (tags: string[]) =>
      leadingTypes(types, typesAmong(types, tags)).map(({ key }) => key)
    expect(leading(['recipe', 'soup'])).toEqual(['soup'])
    expect(leading(['recipe', 'place'])).toEqual(['recipe', 'place'])
  })
})

describe('typeNamed and typeOfOldTag', () => {
  it('takes a tag in any spelling, and an alias of one type only', () => {
    expect(typeNamed(types, '#RECIPE')?.key).toBe('recipe')
    expect(typeNamed(types, 'dish')?.key).toBe('recipe')
    expect(typeNamed(types, 'food')).toBeUndefined()
    const cafe = vaultOf({ 'tags/Cafe\u{301}.md': '---\nkore: tag\n---\n' })
    expect(typeNamed(cafe, 'Caf\u{E9}')?.name).toBe('Caf\u{E9}')
  })

  it('knows an old name by its last part, and leaves other tags alone', () => {
    expect(typeOfOldTag(types, 'type/recipe')?.key).toBe('recipe')
    expect(typeOfOldTag(types, 'type/kitchen/Recipe')?.key).toBe('recipe')
    expect(typeOfOldTag(types, 'type/invoice')).toBeUndefined()
    expect(typeOfOldTag(types, 'dish')).toBeUndefined()
  })
})

describe('newBodyProblem', () => {
  it.each([
    '# Pesto\n\nBasil.',
    '---\n\nBasil.\n\n---\n',
    '---\nBasil\n---\n',
    '    # not a title, but code\n',
    '## Method',
    '#drink #cold\n\nBasil.',
    'I like #recipe notes.',
  ])('takes a body that brings no second title, frontmatter or type: %j', (body) => {
    expect(newBodyProblem(types, 'Pesto', body)).toBeNull()
  })

  it.each([
    ['#\tPasta\n\nBasil.', 'title "Pasta"'],
    ['\n---\ntags: [recipe]\n---\nBasil.', 'frontmatter'],
    ['Basil.\n\n#type/recipe #drink', '#type/recipe'],
    ['#Recipe\n\nBasil.', '#recipe'],
  ])('says what %j brings', (body, problem) => {
    expect(newBodyProblem(types, 'Pesto', body)).toContain(problem)
  })
})

describe('requiredTarget', () => {
  it('asks a person field for the vault’s own person type only where it has one', () => {
    expect(requiredTarget(types, field('person'))).toBeNull()
    const people = vaultOf({ 'tags/person.md': '---\nkore: tag\n---\n# Person\n' })
    expect(requiredTarget(people, field('person'))).toBe('Person')
    expect(requiredTarget(types, field('relation', { target: 'recipe' }))).toBe('Recipe')
    expect(requiredTarget(types, field('relation'))).toBeNull()
  })
})

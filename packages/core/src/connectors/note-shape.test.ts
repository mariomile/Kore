import { describe, expect, it } from 'vitest'
import {
  applyNoteShapePatch,
  defaultNoteShape,
  shapeNoteBody,
  shapeNoteProperties,
  shapedPropertyKey,
  type NoteShapeSpec,
} from './note-shape'

const SPEC: NoteShapeSpec = {
  idKey: 'readwise_id',
  properties: [
    { key: 'category', label: 'Category' },
    { key: 'author', label: 'Author' },
    { key: 'url', label: 'URL' },
  ],
  sections: [
    { id: 'cover', label: 'Cover', on: true },
    { id: 'highlights', label: 'Highlights', on: true },
    { id: 'summary', label: 'Summary', on: false },
  ],
}

describe('note shape', () => {
  it('writes every property under its own key, in the spec order, by default', () => {
    const shape = defaultNoteShape(SPEC)
    expect(
      shapeNoteProperties(SPEC, shape, { url: 'u', author: '[[A]]', category: 'books' }),
    ).toEqual({
      category: 'books',
      author: '[[A]]',
      url: 'u',
    })
  })

  it('drops a property turned off and writes a renamed one under its new key', () => {
    const shape = applyNoteShapePatch(SPEC, defaultNoteShape(SPEC), {
      properties: { category: false, author: 'autore' },
    })
    expect(
      shapeNoteProperties(SPEC, shape, { category: 'books', author: '[[A]]', url: 'u' }),
    ).toEqual({
      autore: '[[A]]',
      url: 'u',
    })
    expect(shapedPropertyKey(shape, 'author')).toBe('autore')
    expect(shapedPropertyKey(shape, 'category')).toBeNull()
    expect(shapedPropertyKey(shape, 'url')).toBe('url')
  })

  it('joins the sections that are on, in the order the user put them', () => {
    const parts = {
      cover: '![c](x)',
      highlights: '## Highlights\n\n- one',
      summary: '## Summary\n\nS',
    }
    expect(shapeNoteBody(defaultNoteShape(SPEC), parts)).toBe('![c](x)\n\n## Highlights\n\n- one')
    const shape = applyNoteShapePatch(SPEC, defaultNoteShape(SPEC), {
      body: [
        { id: 'summary', on: true },
        { id: 'highlights', on: true },
        { id: 'cover', on: false },
      ],
    })
    expect(shapeNoteBody(shape, parts)).toBe('## Summary\n\nS\n\n## Highlights\n\n- one')
  })

  it('skips a section that is on but has nothing to say', () => {
    expect(shapeNoteBody(defaultNoteShape(SPEC), { highlights: '## Highlights' })).toBe(
      '## Highlights',
    )
  })

  it('keeps sections the user left out of a reorder, with their defaults, at the end', () => {
    const shape = applyNoteShapePatch(SPEC, defaultNoteShape(SPEC), {
      body: [{ id: 'highlights', on: true }],
    })
    expect(shape.body).toEqual([
      { id: 'highlights', on: true },
      { id: 'cover', on: true },
      { id: 'summary', on: false },
    ])
  })

  it('refuses keys it cannot write and sections or properties it does not know', () => {
    const base = defaultNoteShape(SPEC)
    const bad = [
      { properties: { nope: false } },
      { properties: { author: 'two words' } },
      { properties: { author: 'tags' } },
      { properties: { author: 'readwise_id' } },
      { properties: { author: 'url' } },
      { properties: { author: 3 } },
      { body: [{ id: 'nope', on: true }] },
      {
        body: [
          { id: 'cover', on: true },
          { id: 'cover', on: false },
        ],
      },
      { body: 'cover' },
    ]
    for (const patch of bad) {
      expect(() => applyNoteShapePatch(SPEC, base, patch), JSON.stringify(patch)).toThrow()
    }
  })

  it('reads a stored shape back over the defaults, ignoring what it no longer knows', () => {
    const shape = applyNoteShapePatch(SPEC, defaultNoteShape(SPEC), {})
    expect(shape).toEqual(defaultNoteShape(SPEC))
    expect(
      defaultNoteShape(SPEC, {
        properties: { author: 'by', gone: 'x' },
        body: [
          { id: 'gone', on: true },
          { id: 'summary', on: true },
        ],
      }),
    ).toEqual({
      properties: { category: 'category', author: 'by', url: 'url' },
      body: [
        { id: 'summary', on: true },
        { id: 'cover', on: true },
        { id: 'highlights', on: true },
      ],
    })
  })
})

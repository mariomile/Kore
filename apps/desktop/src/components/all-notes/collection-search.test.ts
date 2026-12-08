import { describe, expect, it } from 'vitest'
import type { CollectionEntry, CollectionValue, TagType } from '@kore/core'
import { searchCollectionEntries } from './collection-search'

const BOOK_TYPE: TagType = {
  properties: [
    { name: 'Author', key: 'author', type: 'text' },
    { name: 'Status', key: 'status', type: 'select', options: ['to-read', 'done'] },
  ],
}

function stored(value: string): CollectionValue {
  return { value, valueType: 'string', valueNumber: null }
}

function entry(path: string, properties: Record<string, CollectionValue> = {}): CollectionEntry {
  return { path, title: path, mtime: 1, isPinned: false, properties }
}

const ROWS: CollectionEntry[] = [
  entry('a', { author: stored('Le Guin'), status: stored('done') }),
  entry('b', { author: stored('Herbert'), status: stored('to-read') }),
  entry('c', { author: stored('Banks') }),
]

describe('searchCollectionEntries', () => {
  const search = (query: string): string[] =>
    searchCollectionEntries(BOOK_TYPE, ROWS, query).map((row) => row.path)

  it('keeps every row for an empty query', () => {
    expect(search('  ')).toEqual(['a', 'b', 'c'])
  })

  it('matches the title and the cells as shown, case-insensitively', () => {
    expect(search('herbert')).toEqual(['b'])
    expect(search('B')).toEqual(['b', 'c'])
    expect(search('DONE')).toEqual(['a'])
    expect(searchCollectionEntries(BOOK_TYPE, [entry('Città')], 'citta')).toHaveLength(1)
  })

  it('needs every word to match somewhere in the row', () => {
    expect(search('le guin done')).toEqual(['a'])
    expect(search('guin to-read')).toEqual([])
  })
})

import { describe, expect, it } from 'vitest'
import {
  adoptsReadwiseFile,
  mergeReadwiseBook,
  readwiseConnector,
  readwiseHighlightIds,
  renderReadwiseBook,
  type ReadwiseBook,
} from './readwise'

function book(overrides: Partial<ReadwiseBook> = {}): ReadwiseBook {
  return {
    user_book_id: 42,
    title: 'Meditations',
    author: 'Marcus Aurelius',
    category: 'books',
    source_url: null,
    book_tags: [{ name: 'stoic philosophy' }],
    highlights: [
      { id: 2, text: 'Second', location: 20 },
      { id: 1, text: 'First\nline two', location: 10, note: 'Mine' },
      { id: 3, text: 'Gone', location: 30, is_discard: true },
    ],
    ...overrides,
  }
}

describe('renderReadwiseBook', () => {
  it('writes the Readwise type the way the plugin wrote its notes', () => {
    const highlighted = book({
      cover_image_url: 'https://example.com/cover.jpg',
      source_url: 'https://example.com/meditations',
      highlights: [
        { id: 2, text: 'Second', location: 20, highlighted_at: '2026-12-20T09:00:00Z' },
        {
          id: 1,
          text: 'First\nline two',
          location: 10,
          note: 'Mine',
          highlighted_at: '2026-11-02T09:00:00Z',
          tags: [{ name: 'favorite' }],
        },
        { id: 3, text: 'Gone', location: 30, is_discard: true },
      ],
    })

    expect(renderReadwiseBook(highlighted, readwiseConnector.defaultTags)).toBe(
      [
        '---',
        'tags:',
        '  - Readwise',
        '  - stoic-philosophy',
        'category: books',
        'author: "[[Marcus Aurelius]]"',
        'cover: https://example.com/cover.jpg',
        'url: https://example.com/meditations',
        'last_highlighted: 2026-12-20',
        'readwise_id: "42"',
        '---',
        '',
        '![rw-book-cover](https://example.com/cover.jpg)',
        '',
        '## Highlights',
        '',
        '- First',
        '  line two ([View Highlight](https://readwise.io/open/1))',
        '    - Tags: #favorite',
        '    - Note: Mine',
        '- Second ([View Highlight](https://readwise.io/open/2))',
        '',
      ].join('\n'),
    )
  })

  it('links an author whose name holds link characters', () => {
    expect(renderReadwiseBook(book({ author: 'A [B] | C' }), ['Readwise'])).toContain(
      'author: "[[A B C]]"',
    )
  })
})

describe('mergeReadwiseBook', () => {
  it('adds new highlights at the end of the list and keeps user edits', () => {
    const existing = `${renderReadwiseBook(book(), readwiseConnector.defaultTags)}\n## My notes\n\nMy own paragraph.\n`
    const next = book({
      highlights: [
        { id: 2, text: 'Second' },
        { id: 9, text: 'New one', highlighted_at: '2026-12-21T08:00:00Z' },
      ],
    })

    const merged = mergeReadwiseBook(existing, next)

    expect(merged).toBe(
      existing
        .replace(
          '- Second ([View Highlight](https://readwise.io/open/2))\n',
          '- Second ([View Highlight](https://readwise.io/open/2))\n- New one ([View Highlight](https://readwise.io/open/9))\n',
        )
        .replace('readwise_id: "42"', 'readwise_id: "42"\nlast_highlighted: 2026-12-21'),
    )
    expect(readwiseHighlightIds(merged ?? '')).toEqual(new Set([1, 2, 9]))
    expect(mergeReadwiseBook(merged ?? '', next)).toBeNull()
  })
})

describe('a note the Obsidian plugin wrote', () => {
  const pluginNote = [
    '---',
    'tags:',
    '  - Readwise',
    'category: books',
    'url: "https://example.com/meditations"',
    'last_highlighted: 2026-12-01',
    '---',
    '',
    '![rw-book-cover](https://example.com/cover.jpg)',
    '',
    '## Highlights',
    '',
    '',
    '### New highlights added April 13, 2026 at 3:01 PM',
    '- First line two ([Location 10](https://readwise.io/to_kindle?action=open&asin=X&location=10))',
    '',
    '',
    '- Second ([View Highlight](https://read.readwise.io/read/01abc))',
    '',
  ].join('\n')

  it('is adopted and gets only the highlights it lacks, at the end', () => {
    const next = book({
      source_url: 'https://example.com/meditations',
      highlights: [
        { id: 1, text: 'First\nline two', location: 10 },
        { id: 2, external_id: '01ABC', text: 'Second, as edited in Reader', location: 20 },
        { id: 9, text: 'Brand new', location: 90, highlighted_at: '2026-12-21T08:00:00Z' },
      ],
    })

    expect(adoptsReadwiseFile(pluginNote, next)).toBe(true)
    expect(mergeReadwiseBook(pluginNote, next)).toBe(
      `${pluginNote.replace('2026-12-01', '2026-12-21').trimEnd()}\n- Brand new ([View Highlight](https://readwise.io/open/9))\n`,
    )
  })

  it('keeps an older last_highlighted when the new highlight has no date', () => {
    const next = book({ highlights: [{ id: 9, text: 'Undated', location: 90 }] })
    expect(mergeReadwiseBook(pluginNote, next)).toContain('last_highlighted: 2026-12-01')
  })

  it('is not confused with an unrelated note of the same title', () => {
    expect(adoptsReadwiseFile('# Meditations\n\nMy own thoughts.\n', book())).toBe(false)
  })
})

describe('readwiseConnector.fetchNotes', () => {
  it('follows the export cursor and sends the token', async () => {
    const urls: string[] = []
    const pages = [
      { nextPageCursor: 7, results: [book()] },
      {
        nextPageCursor: null,
        results: [book({ user_book_id: 43, title: 'Empty', highlights: [] })],
      },
    ]
    const fetchFn = async (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
      urls.push(String(input))
      expect(new Headers(init?.headers).get('Authorization')).toBe('Token secret')
      return Response.json(pages[urls.length - 1])
    }

    const notes = []
    for await (const note of readwiseConnector.fetchNotes({
      token: 'secret',
      tags: ['readwise'],
      options: {},
      since: new Date('2026-10-01T00:00:00.000Z'),
      fetchFn,
      isStale: () => false,
      hasNote: async () => false,
    })) {
      notes.push(note)
    }

    expect(urls).toEqual([
      'https://readwise.io/api/v2/export/?updatedAfter=2026-10-01T00%3A00%3A00.000Z',
      'https://readwise.io/api/v2/export/?updatedAfter=2026-10-01T00%3A00%3A00.000Z&pageCursor=7',
    ])
    expect(notes.map((note) => [note.sourceId, note.fields])).toEqual([
      ['42', { title: 'Meditations', category: 'Books', author: 'Marcus Aurelius' }],
    ])
  })
})

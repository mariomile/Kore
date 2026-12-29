import { describe, expect, it } from 'vitest'
import {
  adoptsReadwiseFile,
  fetchReadwisePage,
  mergeReadwiseBook,
  readwiseConnector,
  readwiseHighlightIds,
  READWISE_NOTE_SHAPE,
  readwiseTypePageSource,
  renderReadwiseBook,
  type ReadwiseBook,
} from './readwise'
import { applyNoteShapePatch, defaultNoteShape } from './note-shape'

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

describe('a shaped Readwise note', () => {
  const shape = applyNoteShapePatch(READWISE_NOTE_SHAPE, defaultNoteShape(READWISE_NOTE_SHAPE), {
    properties: { category: false, author: 'autore', last_highlighted: 'ultimo' },
    body: [
      { id: 'summary', on: true },
      { id: 'highlights', on: true },
      { id: 'cover', on: false },
    ],
  })
  const shaped = book({
    cover_image_url: 'https://example.com/cover.jpg',
    summary: 'A Roman emperor writes to himself.',
    highlights: [{ id: 1, text: 'First', location: 10, highlighted_at: '2026-11-02T09:00:00Z' }],
  })

  it('writes the properties and sections the user chose, in their order', () => {
    expect(renderReadwiseBook(shaped, ['Readwise'], shape)).toBe(
      [
        '---',
        'tags:',
        '  - Readwise',
        '  - stoic-philosophy',
        'autore: "[[Marcus Aurelius]]"',
        'cover: https://example.com/cover.jpg',
        'ultimo: 2026-11-02',
        'readwise_id: "42"',
        '---',
        '',
        '## Summary',
        '',
        'A Roman emperor writes to himself.',
        '',
        '## Highlights',
        '',
        '- First ([View Highlight](https://readwise.io/open/1))',
        '',
      ].join('\n'),
    )
  })

  it('moves the renamed last-highlighted key forward on merge', () => {
    const existing = renderReadwiseBook(shaped, ['Readwise'], shape)
    const next = book({
      highlights: [{ id: 2, text: 'Later', location: 20, highlighted_at: '2026-12-20T09:00:00Z' }],
    })
    const merged = mergeReadwiseBook(existing, next, shape) ?? ''
    expect(merged).toContain('ultimo: 2026-12-20')
    expect(merged).not.toContain('last_highlighted')
    expect(
      merged.trimEnd().endsWith('- Later ([View Highlight](https://readwise.io/open/2))'),
    ).toBe(true)
  })

  it('adds new highlights above a cover the user put after them', () => {
    const coverLast = applyNoteShapePatch(READWISE_NOTE_SHAPE, shape, {
      body: [
        { id: 'highlights', on: true },
        { id: 'cover', on: true },
      ],
    })
    const existing = renderReadwiseBook(shaped, ['Readwise'], coverLast)
    const next = book({
      highlights: [{ id: 2, text: 'Later', location: 20, highlighted_at: '2026-12-20T09:00:00Z' }],
    })
    expect(mergeReadwiseBook(existing, next, coverLast)).toContain(
      '- Later ([View Highlight](https://readwise.io/open/2))\n\n![rw-book-cover]',
    )
  })

  it('lists on its type page only the columns the notes carry, under their keys', () => {
    const page = readwiseTypePageSource('Readwise', 'Input/Readwise', shape)
    expect(page).toContain('key: autore')
    expect(page).not.toContain('key: category')
    expect(page).toContain('- key: ultimo')
  })

  it('adds no highlights to a note whose Highlights section is off', () => {
    const off = applyNoteShapePatch(READWISE_NOTE_SHAPE, shape, {
      body: [{ id: 'highlights', on: false }],
    })
    const existing = renderReadwiseBook(shaped, ['Readwise'], off)
    expect(existing).not.toContain('## Highlights')
    expect(mergeReadwiseBook(existing, book(), off)).toBeNull()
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
    const linking = '# Meditations\n\nFrom [Marcus](https://readwise.io/open/1), in my words.\n'
    expect(adoptsReadwiseFile(linking, book())).toBe(false)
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

  it('gives every document it can read, then says which it could not', async () => {
    const results = [{ user_book_id: 41, title: 'Garbled', highlights: 'none' }, book()]
    const notes: string[] = []
    const read = async (): Promise<void> => {
      for await (const note of readwiseConnector.fetchNotes({
        token: 'secret',
        tags: ['readwise'],
        options: {},
        since: null,
        fetchFn: async () => Response.json({ nextPageCursor: null, results }),
        isStale: () => false,
        hasNote: async () => false,
      })) {
        notes.push(note.sourceId)
      }
    }

    await expect(read()).rejects.toThrow('Garbled')
    expect(notes).toEqual(['42'])
  })
})

describe('fetchReadwisePage', () => {
  it('asks for the documents named alone, and tells apart the ones it can’t read', async () => {
    const urls: string[] = []
    const page = await fetchReadwisePage({
      token: 'secret',
      tags: ['readwise'],
      since: null,
      cursor: null,
      ids: ['42', '41'],
      fetchFn: async (input) => {
        urls.push(String(input))
        const results = [book(), { user_book_id: 41, title: 7, highlights: 'none' }]
        return Response.json({ nextPageCursor: null, results })
      },
    })

    expect(urls).toEqual(['https://readwise.io/api/v2/export/?ids=42%2C41'])
    expect(page.notes.map((note) => note.sourceId)).toEqual(['42'])
    expect(page.unreadable).toEqual([{ id: '41', title: 'Readwise 41' }])
  })
})

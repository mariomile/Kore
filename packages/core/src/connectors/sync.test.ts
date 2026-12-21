import { beforeEach, describe, expect, it, vi } from 'vitest'
import { createNoteIfAbsent, readNote, writeNote } from '../graph/commands'
import { normalizeConnectorFolder } from './pattern'
import { syncConnector } from './sync'
import type { Connector, ConnectorNote } from './types'

const indexedRows = vi.hoisted(() => new Map<string, string>())

vi.mock('../graph/commands', () => ({
  createNoteIfAbsent: vi.fn(),
  readNote: vi.fn(),
  writeNote: vi.fn(),
}))
vi.mock('../indexing/db', () => {
  const query = {
    value: '',
    select: () => query,
    where: (column: string, _op: string, value: string) => {
      if (column === 'value') {
        query.value = value
      }
      return query
    },
    limit: () => query,
    executeTakeFirst: async () => {
      const notePath = indexedRows.get(query.value)
      return notePath === undefined ? undefined : { notePath }
    },
  }
  return { db: { selectFrom: () => query } }
})

const files = new Map<string, string>()

function note(sourceId: string, title: string, body: string, kind = 'Articles'): ConnectorNote {
  return {
    sourceId,
    title,
    fields: { title, kind },
    source: `---\nsample_id: "${sourceId}"\n---\n${body}\n`,
    merge: (existing) => (existing.includes(body) ? null : `${existing}${body}\n`),
  }
}

function connector(notes: ConnectorNote[]): Connector {
  return {
    id: 'readwise',
    label: 'Sample',
    description: '',
    idKey: 'sample_id',
    defaultFolder: 'Sample',
    defaultPattern: '{title}',
    patternFields: ['title', 'kind'],
    exampleFields: {},
    defaultTags: [],
    options: [],
    dailyHeading: 'Sample',
    tokenUrl: '',
    tokenLabel: '',
    tokenNoun: '',
    overlapMs: 0,
    verify: async () => {},
    async *fetchNotes() {
      yield* notes
    },
  }
}

function run(notes: ConnectorNote[], pattern: string | null = null) {
  return syncConnector({
    connector: connector(notes),
    token: 'token',
    folder: 'Sample/',
    pattern,
    tags: null,
    since: null,
    floor: null,
    generation: 1,
    fetchFn: fetch,
    isStale: () => false,
  })
}

beforeEach(() => {
  files.clear()
  indexedRows.clear()
  vi.mocked(createNoteIfAbsent).mockImplementation(async (path, contents) => {
    if (files.has(path)) {
      return { kind: 'collision' }
    }
    files.set(path, contents)
    return { kind: 'created', modifiedMs: 1 }
  })
  vi.mocked(readNote).mockImplementation(async (path) => {
    const contents = files.get(path)
    if (contents === undefined) {
      throw { kind: 'notFound', message: path }
    }
    return contents
  })
  vi.mocked(writeNote).mockImplementation(async (path, contents) => {
    files.set(path, contents)
  })
})

describe('syncConnector', () => {
  it('creates notes, never overwrites a foreign file, and merges into its own', async () => {
    files.set('Sample/Book.md', '# Book\n\nWritten by someone else\n')

    const first = await run([note('1', 'Book', 'alpha')])

    expect(first).toMatchObject({ created: 1, updated: 0 })
    expect(first.syncedAt).not.toBeNull()
    expect(files.get('Sample/Book.md')).toBe('# Book\n\nWritten by someone else\n')
    expect(files.get('Sample/Book 2.md')).toContain('alpha')

    // Index unaware of the note (another device wrote it): found by reading.
    const second = await run([note('1', 'Book', 'beta')])
    expect(second).toMatchObject({ created: 0, updated: 1 })
    expect(files.get('Sample/Book 2.md')).toContain('beta')

    // Found through the index even after a retitle changed its natural path.
    indexedRows.set('1', 'Sample/Book 2.md')
    const third = await run([note('1', 'Renamed', 'beta')])
    expect(third).toMatchObject({ created: 0, updated: 0 })
    expect(files.has('Sample/Renamed.md')).toBe(false)
  })
})

describe('syncConnector aliases', () => {
  it('recognizes an item another tool wrote under one of its aliases', async () => {
    const aliased = { ...note('not_1', 'Weekly', 'alpha'), aliases: ['uuid-1'] }

    // Indexed elsewhere under the alias: merged into there, no second note.
    files.set('Input/Weekly, 2026-11-27.md', '---\nsample_id: uuid-1\n---\nTheirs\n')
    indexedRows.set('uuid-1', 'Input/Weekly, 2026-11-27.md')
    expect(await run([aliased])).toMatchObject({ created: 0, updated: 1 })
    expect(files.get('Input/Weekly, 2026-11-27.md')).toContain('alpha')
    expect(files.has('Sample/Weekly.md')).toBe(false)

    // Not indexed yet, but at the note's natural path under the alias.
    indexedRows.clear()
    files.set('Sample/Weekly.md', '---\nsample_id: uuid-1\n---\nalpha\n')
    expect(await run([aliased])).toMatchObject({ created: 0, updated: 0 })
    expect(files.has('Sample/Weekly 2.md')).toBe(false)
  })
})

describe('syncConnector naming', () => {
  it('names a file whose pattern renders to nothing by the default pattern, then by its id', async () => {
    const untitled = { ...note('3', '', 'gamma'), fields: { title: '', kind: '' } }
    const result = await run([note('1', 'Book', 'alpha', ''), untitled], '{kind}')

    expect(result).toMatchObject({ created: 2 })
    expect(files.get('Sample/Book.md')).toContain('alpha')
    expect(files.get('Sample/Sample 3.md')).toContain('gamma')
  })
})

describe('syncConnector adoption', () => {
  it('places notes by the user’s pattern and merges into a file another app wrote', async () => {
    files.set('Sample/Articles/Book.md', '# Book\n\nfrom the plugin\n')
    const adoptable: ConnectorNote = {
      ...note('1', 'Book', 'alpha'),
      adopts: (existing) => existing.includes('from the plugin'),
    }
    const tweet = { ...note('2', 'Other', 'beta'), fields: { title: 'Other', kind: 'Tweets' } }

    const result = await run([adoptable, tweet], '{kind}/{title}')

    expect(result).toMatchObject({ created: 1, updated: 1 })
    expect(files.get('Sample/Articles/Book.md')).toBe('# Book\n\nfrom the plugin\nalpha\n')
    expect(files.has('Sample/Articles/Book 2.md')).toBe(false)
    expect(files.get('Sample/Tweets/Other.md')).toContain('beta')
  })
})

describe('syncConnector window', () => {
  it('looks back by the overlap but never before the import floor', async () => {
    const seen: (Date | null)[] = []
    const windowed: Connector = {
      ...connector([]),
      overlapMs: 60_000,
      async *fetchNotes(input) {
        seen.push(input.since)
      },
    }
    const base = {
      connector: windowed,
      token: 'token',
      folder: '',
      pattern: null,
      tags: null,
      generation: 1,
      fetchFn: fetch,
      isStale: () => false,
    }

    await syncConnector({ ...base, since: new Date('2026-10-09T10:00:00Z'), floor: null })
    await syncConnector({
      ...base,
      since: new Date('2026-10-09T10:00:00Z'),
      floor: new Date('2026-10-09T09:59:30Z'),
    })
    await syncConnector({ ...base, since: null, floor: new Date('2026-10-01T00:00:00Z') })

    expect(seen.map((date) => date?.toISOString())).toEqual([
      '2026-10-09T09:59:00.000Z',
      '2026-10-09T09:59:30.000Z',
      '2026-10-01T00:00:00.000Z',
    ])
  })
})

describe('normalizeConnectorFolder', () => {
  it('accepts nested folders and rejects hidden ones', () => {
    expect(normalizeConnectorFolder(' /Library//Readwise/ ')).toBe('Library/Readwise')
    expect(normalizeConnectorFolder('')).toBe('')
    expect(normalizeConnectorFolder('assets/Readwise')).toBe('assets/Readwise')
    expect(() => normalizeConnectorFolder('.hidden')).toThrow()
    expect(() => normalizeConnectorFolder('Library/.cache')).toThrow()
  })
})

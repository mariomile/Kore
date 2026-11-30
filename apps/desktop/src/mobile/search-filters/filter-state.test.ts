import { describe, expect, it } from 'vitest'
import { emptySearchFilters, type LooseFile } from '@kore/core'
import {
  EMPTY_ALL_NOTES_FILTERS,
  buildAllNotesSearch,
  filesForFilters,
  folderSearchQuery,
  hasActiveFilters,
  pendingTagToken,
  searchPlanFor,
  updatedPresetFilter,
  updatedRangeFilter,
  type AllNotesFilters,
  withFilterChange,
} from './filter-state'

function filtersWith(overrides: Partial<AllNotesFilters>): AllNotesFilters {
  return { ...EMPTY_ALL_NOTES_FILTERS, ...overrides }
}

describe('pendingTagToken', () => {
  it('captures a trailing half-typed tag and the query before it', () => {
    expect(pendingTagToken('meeting #bo')).toEqual({ rest: 'meeting', partial: 'bo' })
  })

  it('treats a bare trailing # as an empty partial (list every tag)', () => {
    expect(pendingTagToken('#')).toEqual({ rest: '', partial: '' })
  })

  it('ignores completed tags followed by more text', () => {
    expect(pendingTagToken('#book meeting')).toBeNull()
  })

  it('ignores queries without a trailing tag token', () => {
    expect(pendingTagToken('meeting notes')).toBeNull()
    expect(pendingTagToken('')).toBeNull()
  })
})

describe('buildAllNotesSearch', () => {
  it('passes a plain query through untouched', () => {
    const parsed = buildAllNotesSearch('meeting notes', EMPTY_ALL_NOTES_FILTERS, null)
    expect(parsed.text).toBe('meeting notes')
    expect(parsed.filtered).toBe(false)
    expect(parsed.filters.tags).toEqual([])
  })

  it('holds a trailing half-typed tag out of the search text', () => {
    const parsed = buildAllNotesSearch('meeting #bo', EMPTY_ALL_NOTES_FILTERS, null)
    expect(parsed.text).toBe('meeting')
    expect(parsed.filters.tags).toEqual([])
  })

  it('merges badge filters into the parsed dimensions', () => {
    const filters = filtersWith({
      pinned: true,
      daily: true,
      tags: ['book'],
      linkedTo: { path: 'notes/project.md', title: 'Project X' },
      linkedBy: { path: 'notes/hub.md', title: 'Hub' },
      updated: { label: 'Today', afterMs: 1000, beforeMs: null },
    })

    const parsed = buildAllNotesSearch('quarterly', filters, null)

    expect(parsed.text).toBe('quarterly')
    expect(parsed.filtered).toBe(true)
    expect(parsed.filters).toEqual({
      ...emptySearchFilters(),
      tags: ['book'],
      dailyOnly: true,
      pinnedOnly: true,
      linksTo: null,
      linksToPath: 'notes/project.md',
      linkedFrom: null,
      linkedFromPath: 'notes/hub.md',
      updatedAfterMs: 1000,
      updatedBeforeMs: null,
    })
  })

  it('targets link badges by picked path, so a duplicated title cannot retarget them', () => {
    const filters = filtersWith({ linkedTo: { path: 'notes/alpha-2.md', title: 'Alpha' } })
    const parsed = buildAllNotesSearch('', filters, null)
    expect(parsed.filters.linksTo).toBeNull()
    expect(parsed.filters.linksToPath).toBe('notes/alpha-2.md')
  })

  it('folds the route tag in without duplicating a typed #tag', () => {
    const parsed = buildAllNotesSearch('#book meeting', EMPTY_ALL_NOTES_FILTERS, 'Book')
    expect(parsed.filters.tags).toEqual(['book'])
    expect(parsed.filtered).toBe(true)
  })

  it('lets typed single-value tokens win over badge values', () => {
    const filters = filtersWith({ linkedTo: { path: 'notes/a.md', title: 'A' } })
    const parsed = buildAllNotesSearch('links:B', filters, null)
    expect(parsed.filters.linksTo).toBe('B')
    expect(parsed.filters.linksToPath).toBeNull()
  })

  it('intersects typed and badge date bounds (AND semantics)', () => {
    const filters = filtersWith({ updated: { label: 'x', afterMs: 500, beforeMs: 2000 } })
    const parsed = buildAllNotesSearch('updated:>2026-01-05', filters, null)
    const typedAfter = new Date(2026, 0, 5).getTime()
    expect(parsed.filters.updatedAfterMs).toBe(Math.max(typedAfter, 500))
    expect(parsed.filters.updatedBeforeMs).toBe(2000)
  })
})

describe('folderSearchQuery', () => {
  it('filters to the folder and its subfolders, not a sibling sharing the prefix', () => {
    const parsed = buildAllNotesSearch(
      folderSearchQuery('Active Projects/Kore'),
      EMPTY_ALL_NOTES_FILTERS,
      null,
    )
    expect(parsed.text).toBe('')
    expect(parsed.filters.paths).toEqual(['Active Projects/Kore/'])
  })
})

describe('searchPlanFor', () => {
  it('caps ranked free-text searches', () => {
    const plan = searchPlanFor(buildAllNotesSearch('meeting', EMPTY_ALL_NOTES_FILTERS, null))
    expect(plan).toEqual({ limit: 50 })
  })

  it('caps a phrase-only query as a ranked search too', () => {
    const plan = searchPlanFor(buildAllNotesSearch('"next quarter"', EMPTY_ALL_NOTES_FILTERS, null))
    expect(plan).toEqual({ limit: 50 })
  })

  it('runs no-text queries as the list itself: uncapped, notes-only, pinned first', () => {
    const plan = searchPlanFor(buildAllNotesSearch('', EMPTY_ALL_NOTES_FILTERS, null))
    expect(plan).toEqual({ limit: null, pinnedFirst: true, notesOnly: true })
  })

  it('treats a badge-only query as a list, not a search', () => {
    const filters = filtersWith({ pinned: true })
    const plan = searchPlanFor(buildAllNotesSearch('', filters, null))
    expect(plan).toEqual({ limit: null, pinnedFirst: true, notesOnly: true })
  })

  it('treats a pending #tag token as no text (it is a suggestion, not a search)', () => {
    const plan = searchPlanFor(buildAllNotesSearch('#boo', EMPTY_ALL_NOTES_FILTERS, null))
    expect(plan).toEqual({ limit: null, pinnedFirst: true, notesOnly: true })
  })
})

describe('hasActiveFilters', () => {
  it('is false for the empty set and true for any single badge', () => {
    expect(hasActiveFilters(EMPTY_ALL_NOTES_FILTERS)).toBe(false)
    expect(hasActiveFilters(filtersWith({ pinned: true }))).toBe(true)
    expect(hasActiveFilters(filtersWith({ tags: ['book'] }))).toBe(true)
    expect(hasActiveFilters(filtersWith({ updated: updatedPresetFilter('today') }))).toBe(true)
  })
})

describe('updatedPresetFilter', () => {
  it('resolves presets to local day starts relative to now', () => {
    const now = new Date(2026, 5, 15, 14, 30)
    expect(updatedPresetFilter('today', now)).toEqual({
      label: 'Today',
      afterMs: new Date(2026, 5, 15).getTime(),
      beforeMs: null,
    })
    expect(updatedPresetFilter('week', now).afterMs).toBe(new Date(2026, 5, 9).getTime())
    expect(updatedPresetFilter('month', now).afterMs).toBe(new Date(2026, 4, 17).getTime())
  })
})

describe('updatedRangeFilter', () => {
  it('returns null when both sides are empty', () => {
    expect(updatedRangeFilter('', '')).toBeNull()
  })

  it('makes the end date inclusive by bounding at the next day start', () => {
    const filter = updatedRangeFilter('2026-06-01', '2026-06-15')
    expect(filter).toEqual({
      label: 'Jun 1 – Jun 15',
      afterMs: new Date(2026, 5, 1).getTime(),
      beforeMs: new Date(2026, 5, 16).getTime(),
    })
  })

  it('labels one-sided ranges', () => {
    expect(updatedRangeFilter('2026-06-01', '')?.label).toBe('Since Jun 1')
    expect(updatedRangeFilter('', '2026-06-15')?.label).toBe('Until Jun 15')
  })
})

describe('filesForFilters', () => {
  const file = (name: string, kind: LooseFile['kind'], modifiedMs: number): LooseFile => ({
    path: `Docs/${name}`,
    name,
    extension: name.slice(name.lastIndexOf('.') + 1),
    kind,
    size: 1,
    modifiedMs,
  })
  const files = [
    file('Contract.pdf', 'pdf', 300),
    file('Invoice.pdf', 'pdf', 100),
    file('Photo.jpg', 'image', 200),
  ]

  it('keeps the chosen kind, named like the text, within the Updated range', () => {
    const filters = filtersWith({
      fileKind: 'pdf',
      updated: { label: 'Since', afterMs: 200, beforeMs: null },
    })
    expect(filesForFilters(files, '', filters).map((entry) => entry.name)).toEqual(['Contract.pdf'])
    expect(filesForFilters(files, 'invoice', filtersWith({ fileKind: 'pdf' }))).toEqual([files[1]])
  })

  it('lists no file under a badge only notes can match', () => {
    expect(filesForFilters(files, '', filtersWith({ fileKind: 'pdf', pinned: true }))).toEqual([])
  })
})

describe('withFilterChange', () => {
  it('composes File type with Updated and the other badges with each other', () => {
    const updated = { label: 'Last 7 days', afterMs: 1, beforeMs: null }
    expect(withFilterChange(filtersWith({ updated }), { fileKind: 'pdf' })).toEqual(
      filtersWith({ updated, fileKind: 'pdf' }),
    )
    expect(withFilterChange(filtersWith({ pinned: true }), { tags: ['book'] })).toEqual(
      filtersWith({ pinned: true, tags: ['book'] }),
    )
  })

  it('clears the notes-only badges when a file kind is picked', () => {
    const before = filtersWith({ pinned: true, daily: true, tags: ['book'] })
    expect(withFilterChange(before, { fileKind: 'html' })).toEqual(
      filtersWith({ fileKind: 'html' }),
    )
  })

  it('clears a file kind when a notes-only badge is turned on', () => {
    expect(withFilterChange(filtersWith({ fileKind: 'pdf' }), { tags: ['person'] })).toEqual(
      filtersWith({ tags: ['person'] }),
    )
    expect(withFilterChange(filtersWith({ fileKind: 'pdf' }), { pinned: true })).toEqual(
      filtersWith({ pinned: true }),
    )
  })

  it('keeps the notes-only badges under the Notes kind', () => {
    expect(withFilterChange(filtersWith({ tags: ['book'] }), { fileKind: 'notes' })).toEqual(
      filtersWith({ tags: ['book'], fileKind: 'notes' }),
    )
  })
})

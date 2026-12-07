import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import type { ReactElement } from 'react'
import { setBridge, type NoteListFilter } from '@kore/core'
import { resetOperations, useOperations } from '@/lib/operations'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { RouterProvider, useRouter } from '@/routing/router'
import { expectLocatorToHaveCount } from '@/test-utils/expect'
import { AllNotesScreen } from './all-notes-screen'

/**
 * The All Notes screen over the real query layer and a fake IPC bridge: rows
 * from compiled SQL, tag tabs from settings, the Custom menu from the facet
 * query, and navigation through the real router.
 */

const settingsState = vi.hoisted(
  (): {
    dateFormat: 'mdy' | 'dmy' | 'iso'
    allNotesView: 'list' | 'grid'
    allNotesSort: 'updated-desc' | 'updated-asc' | 'title-asc' | 'title-desc'
    allNotesFileKind: 'html' | null
  } => ({
    dateFormat: 'mdy',
    allNotesView: 'list',
    allNotesSort: 'updated-desc',
    allNotesFileKind: null,
  }),
)
const updateSettings = vi.hoisted(() => vi.fn())
const updateSettingsWith = vi.hoisted(() =>
  vi.fn<
    (
      updater: (current: { folderPagesWithoutSubfolders: string[] }) => {
        folderPagesWithoutSubfolders: string[]
      },
    ) => void
  >(),
)
const openRouteInNewWindow = vi.hoisted(() => vi.fn<() => Promise<boolean>>())

vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    graph: { root: '/g', name: 'g', generation: 1 },
    indexing: false,
  }),
}))
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: {
      editorMarkdownSyntax: 'hide',
      theme: 'system',
      timeFormat: '12h',
      dateFormat: settingsState.dateFormat,
      allNotesFilterTags: ['book', 'person'],
      collectionSorts: {},
      collectionGroups: {},
      collectionTableGroups: {},
      collectionColumns: {},
      collectionViewModes: {},
      collectionSavedViews: {},
      collectionActiveViewId: {},
      allNotesView: settingsState.allNotesView,
      allNotesSort: settingsState.allNotesSort,
      allNotesFileKind: settingsState.allNotesFileKind,
      folderPagesWithoutSubfolders: [],
      uiDensity: 'default',
    },
    updateSettings,
    updateSettingsWith,
  }),
}))
vi.mock('@/lib/windows/open-in-new-window', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/windows/open-in-new-window')>()),
  openRouteInNewWindow,
}))

// Deterministic regardless of the test run's clock: both timestamps are far in
// the past, so the Updated column always renders the short-date form.
const HEALTH_MTIME = new Date(2020, 0, 15, 12, 0).getTime()
const TOKYO_MTIME = new Date(2020, 0, 10, 12, 0).getTime()

// `tags` is the `group_concat` column the list query returns, unit-separated,
// null for an untagged note.
const noteRows = [
  {
    path: 'notes/health.md',
    title: 'Health Stacked',
    mtime: HEALTH_MTIME,
    preview: 'Shop your health goals.',
    tagSchemas: '[null]',
    tags: 'link',
  },
  {
    path: 'notes/tokyo.md',
    title: 'Tokyo Gâteau',
    mtime: TOKYO_MTIME,
    preview: 'Dandelion chocolate.',
    tagSchemas: '[null]',
    tags: 'link',
  },
]
const taggedDailyRow = {
  path: 'daily/2026-06-09.md',
  title: 'June 9, 2026',
  mtime: TOKYO_MTIME,
  preview: 'Daily travel notes.',
  tagSchemas: '[null]',
  tags: 'travel',
}
// Rows of the tag-prefix query `listNoteTags` rides (`used` marks whole tags).
const facetRows = [
  { key: 'book', tag: 'book', count: 3, used: 1 },
  { key: 'travel', tag: 'travel', count: 2, used: 1 },
]

const mockInvoke = vi.fn<(command: string, args: Record<string, unknown>) => Promise<unknown>>()

setBridge({ invoke: mockInvoke, listen: async () => () => {} })

const manyNoteRows = Array.from({ length: 1000 }, (_, index) => ({
  path: `notes/n${index}.md`,
  title: `Note ${index}`,
  mtime: 1_000_000 - index,
  preview: '',
  tagSchemas: '[null]',
  tags: null,
}))

function mockManyNotes(): void {
  mockInvoke.mockImplementation(async (command, args) => {
    if (command !== 'db_query') {
      return null
    }
    const sql = String(args['sql'])
    if (sql.includes('"preview"')) {
      return manyNoteRows
    }
    return []
  })
}

beforeEach(() => {
  resetOperations()
  settingsState.dateFormat = 'mdy'
  settingsState.allNotesView = 'list'
  settingsState.allNotesSort = 'updated-desc'
  settingsState.allNotesFileKind = null
  updateSettings.mockReset()
  openRouteInNewWindow.mockReset().mockResolvedValue(true)
  mockInvoke.mockReset()
  mockInvoke.mockImplementation(async (command, args) => {
    if (command !== 'db_query') {
      return null
    }
    const sql = String(args['sql'])
    const params = args['params'] as unknown[]
    // The list query selects `"preview"` and now folds its tags in with
    // `group_concat`, so it carries a `group by` of its own: the facet query is
    // the one that groups WITHOUT selecting a preview.
    if (sql.includes('"preview"')) {
      // A tag-filtered list narrows with an EXISTS on the folded tag key —
      // only `travel` has matches in this fixture.
      if (sql.includes('exists')) {
        return params.includes('travel') ? [taggedDailyRow] : []
      }
      return noteRows
    }
    if (/group by/i.test(sql)) {
      return facetRows
    }
    // Every tag is a collection: a tag page reads its rows through the
    // collection query (from "tags", by folded key) — no schema needed.
    // Only `travel` has a row here, the tagged daily; property and tag-type
    // reads fall through to the empty default.
    if (sql.includes('from "tags"') && sql.includes('"tag_key" = ?')) {
      return params.includes('travel')
        ? [
            {
              path: taggedDailyRow.path,
              title: taggedDailyRow.title,
              mtime: TOKYO_MTIME,
              isPinned: 0,
            },
          ]
        : []
    }
    return []
  })
})

function RouteProbe(): ReactElement {
  const { route } = useRouter()
  return <output data-testid="route">{JSON.stringify(route)}</output>
}

/** Surfaces the operations store so tests can assert a failure was reported. */
function OperationsProbe(): ReactElement {
  const operations = useOperations()
  return (
    <output data-testid="operations">
      {operations.map((operation) => `${operation.status}:${operation.message ?? ''}`).join('|')}
    </output>
  )
}

function RoutedScreen(): ReactElement {
  const { route } = useRouter()
  return <AllNotesScreen filter={route.kind === 'allNotes' ? route.filter : { kind: 'all' }} />
}

/** Navigates to the already-active route — the sidebar-click-while-here case. */
function ReArrive(): ReactElement {
  const { navigate } = useRouter()
  return (
    <button
      type="button"
      data-testid="re-arrive"
      onClick={() => navigate({ kind: 'allNotes', filter: { kind: 'all' } })}
    >
      re-arrive
    </button>
  )
}

function renderScreen(
  client = new QueryClient({ defaultOptions: { queries: { retry: false } } }),
  filter: NoteListFilter = { kind: 'all' },
) {
  return render(
    <QueryClientProvider client={client}>
      <RouterProvider initialRoute={{ kind: 'allNotes', filter }}>
        {/* The screen fills its container (`h-full`); hand it the viewport
            height so the scroll container gets a real, bounded size. */}
        <div style={{ height: '100vh' }}>
          <RoutedScreen />
        </div>
        <RouteProbe />
        <OperationsProbe />
        <ReArrive />
      </RouterProvider>
    </QueryClientProvider>,
  )
}

function probedRoute(view: Awaited<ReturnType<typeof renderScreen>>): unknown {
  return JSON.parse(view.getByTestId('route').element().textContent ?? 'null')
}

describe('AllNotesScreen', () => {
  it('keeps plain tags in Inbox and updates membership when the last supertag changes', async () => {
    const rows = [
      { ...noteRows[0]!, tags: 'link' },
      { ...noteRows[1]!, tags: 'PrOjEcT', tagSchemas: '["[]"]' },
    ]
    mockInvoke.mockImplementation(async (command, args) => {
      if (command !== 'db_query') return null
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) return rows
      return []
    })
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
    const view = await renderScreen(client)
    await expect.element(view.getByRole('button', { name: 'Inbox · 1' })).toBeVisible()
    await view.getByRole('button', { name: 'Inbox · 1' }).click()
    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'inbox' } })
    await expect.element(view.getByText('Health Stacked')).toBeVisible()
    expect(view.getByText('Tokyo Gâteau').query()).toBeNull()
    await expect
      .element(view.getByRole('button', { name: 'All', exact: true }))
      .toHaveAttribute('aria-pressed', 'false')

    rows[0]!.tags = 'link\u{1F}project'
    rows[0]!.tagSchemas = '[null,"[]"]'
    await client.invalidateQueries({ queryKey: [INDEX_QUERY_SCOPE] })
    await expect.element(view.getByRole('button', { name: 'Inbox · 0' })).toBeVisible()
    await expect.element(view.getByText('Inbox is empty.')).toBeVisible()

    rows[0]!.tags = 'link'
    rows[0]!.tagSchemas = '[null]'
    await client.invalidateQueries({ queryKey: [INDEX_QUERY_SCOPE] })
    await expect.element(view.getByRole('button', { name: 'Inbox · 1' })).toBeVisible()
    await expect.element(view.getByText('Health Stacked')).toBeVisible()
    await view.getByRole('button', { name: 'All', exact: true }).click()
    await expect.element(view.getByText('Tokyo Gâteau')).toBeVisible()
    await view.unmount()
  })

  it('lists non-daily notes with subject, snippet, tags, and updated columns', async () => {
    const view = await renderScreen()

    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()
    await expect.element(view.getByText('Shop your health goals.')).toBeInTheDocument()
    await expect.element(view.getByText('Tokyo Gâteau')).toBeInTheDocument()
    await expectLocatorToHaveCount(view.getByTitle('#link'), 2)
    await expect.element(view.getByText('Jan 15, 2020')).toBeInTheDocument()
    await expect.element(view.getByText('Jan 10, 2020')).toBeInTheDocument()
    await view.unmount()
  })

  it('sorts notes by the selected order and persists the choice', async () => {
    // `isPinned` explicitly false: the shared fixture rows omit the column
    // (undefined), which `listNotes` treats as pinned (`row.isPinned !== 0`)
    // — that would keep both rows in fetch order regardless of sort.
    const rows = [
      { ...noteRows[0]!, isPinned: 0 },
      { ...noteRows[1]!, isPinned: 0 },
    ]
    mockInvoke.mockImplementation(async (command, args) => {
      if (command !== 'db_query') return null
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) return rows
      return []
    })
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    // Default sort (Last updated) puts the more recently edited note first.
    // Polled: the virtualized rows mount a frame after the first text lands.
    const rowTitles = (screen: typeof view): string[] =>
      screen
        .getByRole('button', { name: /Health Stacked|Tokyo Gâteau/ })
        .elements()
        .map((element) => element.textContent ?? '')
    await expect.poll(() => rowTitles(view)).toEqual(['Health Stacked', 'Tokyo Gâteau'])

    await view.getByRole('combobox', { name: 'Sort' }).click()
    await view.getByRole('option', { name: 'Title Z to A' }).click()
    expect(updateSettings).toHaveBeenCalledWith({ allNotesSort: 'title-desc' })
    await view.unmount()

    settingsState.allNotesSort = 'title-desc'
    const reordered = await renderScreen()
    await expect.element(reordered.getByText('Tokyo Gâteau')).toBeInTheDocument()
    await expect.poll(() => rowTitles(reordered)).toEqual(['Tokyo Gâteau', 'Health Stacked'])
    await reordered.unmount()
  })

  it('keeps ISO updated dates on one line', async () => {
    settingsState.dateFormat = 'iso'
    const view = await renderScreen()

    const updated = view.getByText('2020-01-15')
    await expect.element(updated).toHaveClass('whitespace-nowrap')
    expect(updated.element().parentElement?.className ?? '').toContain(
      'grid-cols-[minmax(0,15rem)_minmax(0,1fr)_minmax(0,11rem)_6rem]',
    )
    await view.unmount()
  })

  it('renders a dash, not an epoch date, for a row missing its mtime', async () => {
    mockInvoke.mockImplementation(async (command, args) => {
      if (command !== 'db_query') {
        return null
      }
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) {
        return [
          {
            path: 'notes/legacy.md',
            title: 'Legacy Note',
            mtime: 0,
            preview: '',
            tagSchemas: '[null]',
            tags: null,
          },
        ]
      }
      if (/group by/i.test(sql)) {
        return facetRows
      }
      return []
    })
    const view = await renderScreen()

    await expect.element(view.getByText('Legacy Note')).toBeInTheDocument()
    await expect.element(view.getByText('—')).toBeInTheDocument()
    await view.unmount()
  })

  it('opens a note when its row is clicked', async () => {
    const view = await renderScreen()

    await view.getByRole('button', { name: /Health Stacked/ }).click()

    expect(probedRoute(view)).toEqual({ kind: 'note', path: 'notes/health.md' })
    await view.unmount()
  })

  it('navigates a modifier-clicked note subject in place (no panes mounted)', async () => {
    const view = await renderScreen()

    await view
      .getByRole('button', { name: 'Health Stacked' })
      .click({ modifiers: ['ControlOrMeta'] })

    await vi.waitFor(() =>
      expect(probedRoute(view)).toEqual({ kind: 'note', path: 'notes/health.md' }),
    )
    expect(view.getByRole('button', { name: /Trash \(/ }).query()).toBeNull()
    await view.unmount()
  })

  describe('File type', () => {
    // Two loose pages no note references: the vault catalog lists them and the
    // assets query (the default empty rows) finds no note pointing at them.
    const PAGE_MTIME = new Date(2020, 0, 12, 12, 0).getTime()
    beforeEach(() => {
      const notesImplementation = mockInvoke.getMockImplementation()!
      mockInvoke.mockImplementation(async (command, args) =>
        command === 'list_attachments'
          ? [
              { path: 'Decks/zeta-deck.html', size: 2048, modifiedMs: PAGE_MTIME },
              { path: 'alpha-page.html', size: 1024, modifiedMs: PAGE_MTIME - 1 },
            ]
          : await notesImplementation(command, args),
      )
    })

    it('lists files as rows in the list view, in the page sort', async () => {
      settingsState.allNotesFileKind = 'html'
      settingsState.allNotesSort = 'title-asc'
      const view = await renderScreen()

      const rows = (): string[] =>
        view
          .getByRole('button', { name: /alpha-page|zeta-deck/ })
          .elements()
          .map((element) => element.getAttribute('title') ?? '')
      await expect.poll(rows).toEqual(['alpha-page.html', 'Decks/zeta-deck.html'])
      expect(view.getByTestId('file-card-cover').query()).toBeNull()
      expect(view.getByText('Health Stacked').query()).toBeNull()
      await view.unmount()
    })

    it('lists the PDFs and HTML pages among the notes with no File type', async () => {
      const view = await renderScreen()
      await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()
      // No section of their own: the pages are rows of the notes' list,
      // the older ones after the notes in the default newest-first sort.
      expect(view.getByRole('region', { name: 'Files' }).query()).toBeNull()
      const row = view.getByRole('button', { name: /alpha-page/ })
      await expect.element(row).toBeInTheDocument()
      await expect.element(view.getByRole('button', { name: /zeta-deck/ })).toBeInTheDocument()
      await view.unmount()
    })

    it('keeps the pages off a tag’s list and the Inbox', async () => {
      const view = await renderScreen(undefined, { kind: 'inbox' })
      await expect.element(view.getByRole('combobox', { name: 'File type' })).toBeVisible()
      expect(view.getByText('alpha-page').query()).toBeNull()
      await view.unmount()
    })

    it('keeps the File type menu on the Inbox', async () => {
      const view = await renderScreen(undefined, { kind: 'inbox' })
      await expect.element(view.getByRole('combobox', { name: 'File type' })).toBeVisible()
      await view.unmount()
    })

    it('turns a file kind back to notes when Inbox or a type chip narrows the notes', async () => {
      settingsState.allNotesFileKind = 'html'
      const view = await renderScreen()
      await expect.element(view.getByText('alpha-page')).toBeVisible()

      await view.getByRole('button', { name: '#person' }).click()
      expect(updateSettings).toHaveBeenCalledWith({ allNotesFileKind: null })
      expect(probedRoute(view)).toEqual({
        kind: 'allNotes',
        filter: { kind: 'all', tag: 'person' },
      })
      await view.unmount()
    })

    it('lists the whole vault when a file kind is picked on the Inbox', async () => {
      const view = await renderScreen(undefined, { kind: 'inbox' })
      await view.getByRole('combobox', { name: 'File type' }).click()
      await view.getByRole('option', { name: 'HTML pages' }).click()

      expect(updateSettings).toHaveBeenCalledWith({ allNotesFileKind: 'html' })
      expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all' } })
      await view.unmount()
    })
  })

  it('renders pinned tags from settings as tabs that filter All notes in place', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await expect.element(view.getByRole('button', { name: '#person' })).toBeInTheDocument()
    await view.getByRole('button', { name: '#book' }).click()

    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all', tag: 'book' } })
    // A chip only narrows the list: the page stays All notes, its filter tabs
    // stay put with the chip lit, and the tag's own page is not opened.
    await expect.element(view.getByRole('heading', { name: 'Notes' })).toBeInTheDocument()
    await expect.element(view.getByRole('group', { name: 'Filter by type' })).toBeInTheDocument()
    await expect
      .element(view.getByRole('button', { name: '#book' }))
      .toHaveAttribute('aria-pressed', 'true')
    expect(view.getByRole('button', { name: 'Configure #book' }).query()).toBeNull()
    await expect.element(view.getByText('No #book notes yet')).toBeInTheDocument()
    expect(view.getByText('Health Stacked').query()).toBeNull()

    await view.getByRole('button', { name: 'All', exact: true }).click()
    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all' } })
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()
    await view.unmount()
  })

  it('opens a routed tag as its own page', async () => {
    const view = await renderScreen(undefined, { kind: 'tag', tag: 'book' })
    // The tag renders as its own page: the tag is the title and the filter
    // tabs stay behind on the unfiltered view.
    await expect.element(view.getByRole('heading', { name: 'Book' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'All notes' }).query()).toBeNull()
    expect(view.getByRole('group', { name: 'Filter by type' }).query()).toBeNull()
    await expect.element(view.getByText('No #book notes yet')).toBeInTheDocument()
    expect(view.getByText('Health Stacked').query()).toBeNull()
    await expect.element(view.getByRole('button', { name: 'New note' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'New note' }).element().textContent?.trim()).toBe('')
    await view.unmount()
  })

  it('deals a folder page’s subfolders as cards in the grid view', async () => {
    settingsState.allNotesView = 'grid'
    mockInvoke.mockImplementation(async (command, args) => {
      if (command !== 'db_query') {
        return null
      }
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) {
        return [{ ...noteRows[0], path: 'CRM/People/health.md' }]
      }
      if (sql.includes('"notes"."title"') && !sql.includes('where')) {
        return [
          { path: 'CRM/People/health.md', title: 'Health Stacked' },
          { path: 'CRM/People/Team/ada.md', title: 'Ada' },
        ]
      }
      if (sql.includes('row_number()')) {
        return [{ folder: 'CRM/People/Team', path: 'CRM/People/Team/ada.md', title: 'Ada' }]
      }
      return []
    })
    const view = await renderScreen(undefined, { kind: 'folder', folder: 'CRM/People' })

    // Each subfolder is a card peeking at its newest notes, with its counts.
    const subfolders = view
      .getByTestId('all-notes-scroll')
      .getByRole('list', { name: 'Subfolders' })
    await expect.element(subfolders.getByText('Ada')).toBeInTheDocument()
    await expect.element(subfolders.getByText('1 note')).toBeInTheDocument()
    await view.unmount()
  })

  it('renders a folder as its own page: breadcrumb, subfolders, filtered notes', async () => {
    const folderRows = [
      { ...noteRows[0], path: 'CRM/People/health.md' },
      { ...noteRows[1], path: 'CRM/People/tokyo.md' },
    ]
    const listed: unknown[][] = []
    const listedSql: string[] = []
    mockInvoke.mockImplementation(async (command, args) => {
      if (command !== 'db_query') {
        return null
      }
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) {
        listed.push(args['params'] as unknown[])
        listedSql.push(sql)
        return folderRows
      }
      // The folder tree reads every indexed path and title.
      if (sql.includes('"notes"."title"') && !sql.includes('where')) {
        return [...folderRows, { path: 'CRM/People/Team/ada.md', title: 'Ada' }]
      }
      // The subfolder cards' peek: each folder's newest notes.
      if (sql.includes('row_number()')) {
        return [{ folder: 'CRM/People/Team', path: 'CRM/People/Team/ada.md', title: 'Ada' }]
      }
      return []
    })
    const view = await renderScreen(undefined, { kind: 'folder', folder: 'CRM/People' })

    await expect.element(view.getByRole('heading', { name: 'People' })).toBeInTheDocument()
    // In the list view each subfolder is a row of the table, above the notes,
    // with its counts (the grid deals them as cards).
    const subfolder = view.getByTestId('all-notes-scroll').getByRole('button', { name: /^Team/ })
    await expect.element(subfolder).toBeInTheDocument()
    await expect.element(subfolder).toHaveTextContent('1 note')
    await expect.element(view.getByText('Tokyo Gâteau')).toBeInTheDocument()
    expect(listed.at(-1)).toContain('CRM/People/')
    // Subfolders are included unless the folder's settings turn them off.
    expect(listedSql.at(-1)).not.toContain('instr(')
    await view.getByRole('button', { name: 'Folder settings' }).click()
    await page.getByRole('switch', { name: 'Include subfolders' }).click()
    expect(updateSettingsWith.mock.lastCall?.[0]({ folderPagesWithoutSubfolders: [] })).toEqual({
      folderPagesWithoutSubfolders: ['CRM/People'],
    })
    await userEvent.keyboard('{Escape}')
    // The filter box narrows by title, client-side.
    await view.getByRole('searchbox', { name: 'Filter notes' }).fill('tokyo')
    await expect.element(view.getByText('Health Stacked')).not.toBeInTheDocument()
    await expect.element(view.getByText('Tokyo Gâteau')).toBeInTheDocument()

    await subfolder.click()
    expect(probedRoute(view)).toEqual({
      kind: 'allNotes',
      filter: { kind: 'folder', folder: 'CRM/People/Team' },
    })
    await view
      .getByRole('navigation', { name: 'Parent folders' })
      .getByRole('button', { name: 'CRM' })
      .click()
    expect(probedRoute(view)).toEqual({
      kind: 'allNotes',
      filter: { kind: 'folder', folder: 'CRM' },
    })
    await view.unmount()
  })

  it('renders a tag with no definition note as a collection table, with the schema gear', async () => {
    const view = await renderScreen(undefined, { kind: 'tag', tag: 'book' })

    // `#book` has no definition note in this fixture, yet every tag is a
    // collection: the page is the zero-property table (Title and Updated),
    // no "Create a collection" step, and the header gear plus the table's
    // "+" both open the schema dialog.
    await expect.element(view.getByRole('button', { name: 'Sort by Title' })).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: 'Sort by Updated' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'Create a collection' }).query()).toBeNull()
    expect(view.getByRole('button', { name: 'List view' }).query()).toBeNull()
    await expect.element(view.getByRole('button', { name: 'Add property' })).toBeInTheDocument()

    await view.getByRole('button', { name: 'Configure #book' }).click()
    await expect.element(page.getByRole('dialog', { name: 'Book' })).toBeInTheDocument()
    await view.unmount()
  })

  it('re-anchors to the top when re-arriving on the same route', async () => {
    mockManyNotes()
    const view = await renderScreen()
    await expect.element(view.getByText('Note 0', { exact: true })).toBeInTheDocument()

    const scroller = view.getByTestId('all-notes-scroll').element()
    scroller.scrollTop = 400
    expect(scroller.scrollTop).toBe(400)

    // Same-route navigation pushes no entry, but the router clears the saved
    // offset and bumps arrivalSeq — the list must re-anchor, not stay put.
    await view.getByTestId('re-arrive').click()

    await vi.waitFor(() => expect(scroller.scrollTop).toBe(0))
    await view.unmount()
  })

  it('renders rows from a warm cache without a refetch', async () => {
    // The app client uses staleTime: Infinity, so returning to All Notes with
    // fresh cached data commits exactly one render — no fetch, no follow-up.
    // virtua windows against its parent (the scroll container) and measures it a
    // microtask later, so the rows arrive a tick after that lone render. The
    // regression guarded here is a permanently blank list, not the tick.
    const client = new QueryClient({
      defaultOptions: { queries: { retry: false, staleTime: Infinity } },
    })
    client.setQueryData(
      [INDEX_QUERY_SCOPE, '/g', 'all-notes', null],
      [
        {
          path: 'notes/health.md',
          title: 'Health Stacked',
          snippet: 'Shop your health goals.',
          tags: ['link'],
          mtime: HEALTH_MTIME,
        },
        {
          path: 'notes/tokyo.md',
          title: 'Tokyo Gâteau',
          snippet: 'Dandelion chocolate.',
          tags: ['link'],
          mtime: TOKYO_MTIME,
        },
      ],
    )
    client.setQueryData([INDEX_QUERY_SCOPE, '/g', 'all-notes-tags'], facetRows)

    const view = await renderScreen(client)

    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()
    await expect.element(view.getByText('Tokyo Gâteau')).toBeInTheDocument()
    await view.unmount()
  })

  it('virtualizes long lists instead of rendering every row', async () => {
    mockManyNotes()

    const view = await renderScreen()

    await expect.element(view.getByText('Note 0', { exact: true })).toBeInTheDocument()
    const rendered = view.getByTestId('all-notes-scroll').element().querySelectorAll('li')
    expect(rendered.length).toBeGreaterThan(0)
    // The list is uncapped, but only the scroll window (plus buffer) mounts.
    expect(rendered.length).toBeLessThan(100)
    await view.unmount()
  })

  it('offers unpinned tags in the Custom combobox and shows the chosen one', async () => {
    const view = await renderScreen()

    // `book` is pinned, so the combobox offers only `travel` (with its count).
    await view.getByRole('button', { name: 'Custom' }).click()
    const listbox = page.getByRole('listbox')
    await expect.element(listbox).toHaveTextContent('#travel')
    await expect.element(listbox).toHaveTextContent('2')
    expect(listbox.element().textContent).not.toContain('#book')

    await page.getByRole('option', { name: /#travel/ }).click()

    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all', tag: 'travel' } })
    // The list narrows in place: the tagged daily is listed, the untagged
    // notes are not, and the page is still All notes.
    await expect.element(view.getByText('June 9, 2026')).toBeInTheDocument()
    expect(view.getByText('Health Stacked').query()).toBeNull()
    await expect.element(view.getByRole('heading', { name: 'Notes' })).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: /#travel/ })).toBeInTheDocument()
    await view.getByRole('button', { name: 'June 9, 2026' }).click()
    expect(probedRoute(view)).toEqual({ kind: 'daily', date: '2026-06-09' })
    await view.unmount()
  })

  it('filters by an arbitrary typed tag from the Custom combobox', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByRole('button', { name: 'Custom' }).click()
    const input = page.getByPlaceholder('Filter by any type…')

    // An exact existing tag isn't duplicated as a "Filter by" item.
    await input.fill('travel')
    expect(page.getByRole('option', { name: /Filter by/ }).query()).toBeNull()

    // A leading `#` is accepted, and the tag need not exist in the index.
    await input.fill('#zettel')
    await page.getByRole('option', { name: 'Filter by #zettel' }).click()

    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all', tag: 'zettel' } })
    await expect.element(view.getByText('No #zettel notes yet')).toBeInTheDocument()
    await view.unmount()
  })

  it('matches facets case-insensitively in the Custom combobox', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByRole('button', { name: 'Custom' }).click()
    const input = page.getByPlaceholder('Filter by any type…')
    await input.fill('TRAVEL')

    // cmdk's default filter (command-score) folds case like `foldTag` does,
    // so a differently-cased query keeps the existing facet reachable instead
    // of dead-ending with a hidden list and a suppressed "Filter by" offer.
    await expect.element(page.getByRole('option', { name: /#travel/ })).toBeInTheDocument()
    expect(page.getByRole('option', { name: /Filter by/ }).query()).toBeNull()

    await page.getByRole('option', { name: /#travel/ }).click()
    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all', tag: 'travel' } })
    await view.unmount()
  })
})

describe('AllNotesScreen — selection and bulk trash', () => {
  it('selects a row on click and reveals the floating bulk actions', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    // Clicking the row body (the snippet, not a button) selects without opening.
    await view.getByText('Shop your health goals.').click()
    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all' } })
    const trashButton = view.getByRole('button', { name: /Trash \(1\)/ })
    await expect.element(trashButton).toBeInTheDocument()
    // The bulk actions float over the list, never inside the header: three
    // buttons appearing in a wrapping header grow it by a line the first time
    // a row is selected, which pushes the list down between the two clicks of
    // a double-click. Assert the placement, not just the button.
    expect(trashButton.element().closest('header')).toBeNull()

    // ⌘-click a second row extends the selection.
    await view.getByText('Dandelion chocolate.').click({ modifiers: ['Meta'] })
    await expect.element(view.getByRole('button', { name: /Trash \(2\)/ })).toBeInTheDocument()
    expect(openRouteInNewWindow).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('range-selects rows with Shift-click', async () => {
    const rows = [
      {
        path: 'notes/a.md',
        title: 'Note A',
        mtime: 3,
        preview: 'alpha',
        tagSchemas: '[null]',
        tags: null,
      },
      {
        path: 'notes/b.md',
        title: 'Note B',
        mtime: 2,
        preview: 'bravo',
        tagSchemas: '[null]',
        tags: null,
      },
      {
        path: 'notes/c.md',
        title: 'Note C',
        mtime: 1,
        preview: 'charlie',
        tagSchemas: '[null]',
        tags: null,
      },
    ]
    mockInvoke.mockImplementation(async (command, args) => {
      if (command !== 'db_query') {
        return null
      }
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) {
        return sql.includes('exists') ? [] : rows
      }
      if (/group by/i.test(sql)) {
        return facetRows
      }
      return []
    })
    const view = await renderScreen()
    await expect.element(view.getByText('Note A')).toBeInTheDocument()

    // Click the first row's body (the snippet), then Shift-click the third →
    // the whole range is selected (the row passes the modifier through).
    await view.getByText('alpha').click()
    await view.getByText('charlie').click({ modifiers: ['Shift'] })

    await expect.element(view.getByRole('button', { name: /Trash \(3\)/ })).toBeInTheDocument()
    await view.unmount()
  })

  it('opens a note on double-click', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByText('Shop your health goals.').dblClick()
    expect(probedRoute(view)).toEqual({ kind: 'note', path: 'notes/health.md' })
    await view.unmount()
  })

  it('drives selection from the keyboard and opens with Return', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await userEvent.keyboard('{ArrowDown}') // selects the first row
    await expect.element(view.getByRole('button', { name: /Trash \(1\)/ })).toBeInTheDocument()

    await userEvent.keyboard('{Enter}')
    expect(probedRoute(view)).toEqual({ kind: 'note', path: 'notes/health.md' })
    expect(openRouteInNewWindow).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('clears the selection on Escape', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByText('Shop your health goals.').click()
    await expect.element(view.getByRole('button', { name: /Trash \(1\)/ })).toBeInTheDocument()

    await userEvent.keyboard('{Escape}')
    expect(view.getByRole('button', { name: /Trash \(/ }).query()).toBeNull()
    await view.unmount()
  })

  it('bulk-trashes the selection to the OS trash and drops the rows', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByText('Shop your health goals.').click()
    await view.getByText('Dandelion chocolate.').click({ modifiers: ['Meta'] })
    await view.getByRole('button', { name: /Trash \(2\)/ }).click()

    // Confirm, then the two notes go to the trash via `note_delete`.
    await expect.element(page.getByText('Trash 2 notes?')).toBeInTheDocument()
    await page.getByRole('button', { name: 'Trash', exact: true }).click()

    await vi.waitFor(() => {
      expect(mockInvoke).toHaveBeenCalledWith('note_delete', {
        path: 'notes/health.md',
        generation: 1,
      })
      expect(mockInvoke).toHaveBeenCalledWith('note_delete', {
        path: 'notes/tokyo.md',
        generation: 1,
      })
    })
    // Optimistic removal: the rows leave at once — the test harness has no file
    // watcher to drive the reindex that would otherwise refresh the list.
    await expectLocatorToHaveCount(view.getByText('Health Stacked'), 0)
    expect(view.getByText('Tokyo Gâteau').query()).toBeNull()
    await view.unmount()
  })

  it('opens the confirm dialog from the ⌘⌫ shortcut', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByText('Shop your health goals.').click()
    await userEvent.keyboard('{Meta>}{Backspace}{/Meta}')

    await expect.element(page.getByText('Trash 1 note?')).toBeInTheDocument()
    await view.unmount()
  })

  it('does not offer bulk trash for a tagged daily note', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByRole('button', { name: /Custom/ }).click()
    await page.getByRole('option', { name: /#travel/ }).click()
    await expect.element(view.getByText('June 9, 2026')).toBeInTheDocument()

    await view.getByRole('button', { name: 'Select note' }).click()
    expect(view.getByRole('button', { name: /Trash \(/ }).query()).toBeNull()

    await userEvent.keyboard('{Meta>}{Backspace}{/Meta}')
    expect(page.getByText('Trash 1 note?').query()).toBeNull()
    expect(mockInvoke.mock.calls.some(([command]) => command === 'note_delete')).toBe(false)
    await view.unmount()
  })

  it('does not open a note when Return activates a focused header button', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    // Select a note, then send Return to the New note button: a focused control
    // owns Return, so the document-level shortcut must back off and not open.
    await view.getByText('Shop your health goals.').click()
    view
      .getByRole('button', { name: /New note/ })
      .element()
      .dispatchEvent(
        new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }),
      )

    expect(probedRoute(view)).toEqual({ kind: 'allNotes', filter: { kind: 'all' } })
    await view.unmount()
  })

  it('closes the confirm and reports the failure via the operations toast', async () => {
    mockInvoke.mockImplementation(async (command, args) => {
      if (command === 'note_delete') {
        throw new Error('disk on fire')
      }
      if (command !== 'db_query') {
        return null
      }
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) {
        return sql.includes('exists') ? [] : noteRows
      }
      if (/group by/i.test(sql)) {
        return facetRows
      }
      return []
    })
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByText('Shop your health goals.').click()
    await view.getByRole('button', { name: /Trash \(1\)/ }).click()
    await expect.element(page.getByText('Trash 1 note?')).toBeInTheDocument()
    await page.getByRole('button', { name: 'Trash', exact: true }).click()

    // The confirm closes either way; the reason lands in the operations toast.
    await expectLocatorToHaveCount(page.getByText('Trash 1 note?'), 0)
    await expect.element(view.getByTestId('operations')).toHaveTextContent('failed:disk on fire')
    // The note that failed to trash is left in the list and stays selected, so
    // the bulk action is still available for an immediate retry (no re-select).
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: /Trash \(1\)/ })).toBeInTheDocument()
    await view.unmount()
  })

  it('keeps trashed rows gone on a partial failure (no index resurrection)', async () => {
    // health trashes; tokyo fails. The index still lists health until the
    // watcher reindexes, so a refetch here would wrongly bring it back.
    mockInvoke.mockImplementation(async (command, args) => {
      if (command === 'note_delete') {
        if (args['path'] === 'notes/tokyo.md') {
          throw new Error('locked')
        }
        return null
      }
      if (command !== 'db_query') {
        return null
      }
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) {
        return sql.includes('exists') ? [] : noteRows
      }
      if (/group by/i.test(sql)) {
        return facetRows
      }
      return []
    })
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByText('Shop your health goals.').click()
    await view.getByText('Dandelion chocolate.').click({ modifiers: ['Meta'] })
    await view.getByRole('button', { name: /Trash \(2\)/ }).click()
    await expect.element(page.getByText('Trash 2 notes?')).toBeInTheDocument()
    await page.getByRole('button', { name: 'Trash', exact: true }).click()

    // The successfully-trashed note stays gone; the failed one stays selected.
    await expectLocatorToHaveCount(view.getByText('Health Stacked'), 0)
    await expect.element(view.getByText('Tokyo Gâteau')).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: /Trash \(1\)/ })).toBeInTheDocument()
    await view.unmount()
  })

  it('ignores a second confirm click while a trash is in flight', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByText('Shop your health goals.').click()
    await view.getByRole('button', { name: /Trash \(1\)/ }).click()
    await expect.element(page.getByText('Trash 1 note?')).toBeInTheDocument()

    const confirm = page
      .getByRole('button', { name: 'Trash', exact: true })
      .element() as HTMLElement
    confirm.click()
    confirm.click() // a rapid second click must not double-delete

    await expectLocatorToHaveCount(page.getByText('Trash 1 note?'), 0)
    const healthDeletes = mockInvoke.mock.calls.filter(
      ([command, args]) => command === 'note_delete' && args['path'] === 'notes/health.md',
    )
    expect(healthDeletes).toHaveLength(1)
    await view.unmount()
  })
})

describe('AllNotesScreen grid view', () => {
  it('switches to the card grid through the layout toggle', async () => {
    const view = await renderScreen()
    await expect.element(view.getByText('Health Stacked')).toBeInTheDocument()

    await view.getByRole('button', { name: 'Grid view' }).click()
    expect(updateSettings).toHaveBeenCalledWith({ allNotesView: 'grid' })
    await view.unmount()
  })

  it('renders cards with previews and opens a note on click', async () => {
    settingsState.allNotesView = 'grid'
    const view = await renderScreen()

    // Card previews render (the table renders them too, but the grid has no
    // table columns — the Updated header is the table's marker).
    await expect.element(view.getByText('Shop your health goals.')).toBeInTheDocument()
    expect(view.getByText('Updated', { exact: true }).query()).toBeNull()

    // The card's button covers the whole card (all-notes-grid.tsx).
    await view.getByRole('button', { name: 'Health Stacked' }).click()
    expect(probedRoute(view)).toEqual({ kind: 'note', path: 'notes/health.md' })
    await view.unmount()
  })

  it('aligns the first card in each masonry column to the same top edge', async () => {
    settingsState.allNotesView = 'grid'
    const view = await renderScreen()

    await expect.element(view.getByTestId('all-notes-grid')).toBeInTheDocument()
    const cards = view.getByTestId('all-notes-grid').element().querySelectorAll('button')
    expect(cards.length).toBeGreaterThanOrEqual(2)
    expect(cards[0]?.getBoundingClientRect().top).toBe(cards[1]?.getBoundingClientRect().top)
    await view.unmount()
  })

  it('keeps a body-less card as short as its own content beside a taller one', async () => {
    settingsState.allNotesView = 'grid'
    mockInvoke.mockImplementation(async (command, args) => {
      if (command !== 'db_query') {
        return null
      }
      const sql = String(args['sql'])
      if (sql.includes('"preview"')) {
        return [
          {
            path: 'notes/long.md',
            title: 'Long note',
            tagSchemas: '[null]',
            mtime: HEALTH_MTIME,
            preview:
              'A deliberately long preview that wraps across several lines and makes this card much taller than a neighbor that has no body at all.',
            tags: null,
          },
          {
            path: 'notes/empty.md',
            title: 'Empty note',
            mtime: TOKYO_MTIME,
            preview: '',
            tagSchemas: '[null]',
            tags: null,
          },
        ]
      }
      return []
    })
    const view = await renderScreen()

    await expect.element(view.getByTestId('all-notes-grid')).toBeInTheDocument()
    await expect.element(view.getByText('Empty note')).toBeInTheDocument()
    const cards = view.getByTestId('all-notes-grid').element().querySelectorAll('button')
    expect(cards).toHaveLength(2)
    const tall = cards[0]?.getBoundingClientRect()
    const empty = cards[1]?.getBoundingClientRect()
    // Masonry: each card is as tall as its note, never stretched to a row.
    expect(tall?.top).toBe(empty?.top)
    expect(empty?.height ?? 0).toBeLessThan(tall?.height ?? 0)
    await view.unmount()
  })
})

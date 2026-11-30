import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import type { ReactElement } from 'react'
import { setBridge } from '@kore/core'
import { RouterProvider } from '@/routing/router'
import { AllNotesScreen } from './all-notes-screen'

/**
 * The Collection flow end-to-end over the real query layer and a fake IPC
 * bridge (TDR 0005): the tag's type comes out of compiled `tag_types` SQL,
 * the table renders its schema columns from compiled collection SQL, and an
 * inline cell edit lands as a frontmatter write on disk (`note_read` →
 * patch → `note_write`) — the full read/write loop with no module mocked.
 */

const settingsState = vi.hoisted(
  (): {
    allNotesView: 'list' | 'table' | 'board' | 'grid'
    collectionViewModes: Record<string, 'list' | 'table' | 'board' | 'grid'>
    collectionGroups: Record<string, string>
    collectionSavedViews: Record<string, unknown[]>
    collectionActiveViewId: Record<string, string>
  } => ({
    allNotesView: 'list',
    collectionViewModes: {},
    collectionGroups: {},
    collectionSavedViews: {},
    collectionActiveViewId: {},
  }),
)
const updateSettings = vi.hoisted(() => vi.fn())
const updateSettingsWith = vi.hoisted(() => vi.fn())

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
      dateFormat: 'mdy',
      allNotesFilterTags: [],
      collectionSorts: {},
      collectionGroups: settingsState.collectionGroups,
      collectionTableGroups: {},
      collectionColumns: {},
      collectionViewModes: settingsState.collectionViewModes,
      collectionSavedViews: settingsState.collectionSavedViews,
      collectionActiveViewId: settingsState.collectionActiveViewId,
      allNotesView: settingsState.allNotesView,
      allNotesFileKind: null,
      uiDensity: 'default',
    },
    updateSettings,
    updateSettingsWith,
  }),
}))

const BOOK_SCHEMA_JSON = JSON.stringify([
  { name: 'Author', key: 'author', type: 'text' },
  { name: 'Status', key: 'status', type: 'select', options: ['to-read', 'done'] },
  { name: 'Priority', key: 'priority', type: 'select', options: ['high', 'low'] },
])

const DISPOSSESSED_SOURCE = '---\nauthor: Le Guin\n---\n# The Dispossessed\n\n#book\n'

const collectionRows = [
  {
    path: 'notes/dispossessed.md',
    title: 'The Dispossessed',
    mtime: new Date(2020, 0, 15).getTime(),
    is_pinned: 0,
  },
  {
    path: 'notes/dune.md',
    title: 'Dune',
    mtime: new Date(2020, 0, 10).getTime(),
    is_pinned: 0,
  },
]
const propertyRows = [
  {
    note_path: 'notes/dispossessed.md',
    key: 'author',
    value: 'Le Guin',
    value_type: 'string',
    value_number: null,
  },
  {
    note_path: 'notes/dune.md',
    key: 'status',
    value: 'to-read',
    value_type: 'string',
    value_number: null,
  },
  {
    note_path: 'notes/dispossessed.md',
    key: 'priority',
    value: 'high',
    value_type: 'string',
    value_number: null,
  },
]

const mockInvoke = vi.fn<(command: string, args: Record<string, unknown>) => Promise<unknown>>()

/** The tags that build on `#book`, as the inheritance pass stored them. */
let bookDescendants: string[] = []
/** `#book`'s stored type, as `tag_types` holds it (views included when set). */
let bookTypeJson = BOOK_SCHEMA_JSON

setBridge({ invoke: mockInvoke, listen: async () => () => {} })

beforeEach(() => {
  settingsState.allNotesView = 'list'
  settingsState.collectionViewModes = {}
  settingsState.collectionGroups = {}
  settingsState.collectionSavedViews = {}
  settingsState.collectionActiveViewId = {}
  updateSettings.mockReset()
  updateSettingsWith.mockReset()
  mockInvoke.mockReset()
  bookDescendants = []
  bookTypeJson = BOOK_SCHEMA_JSON
  mockInvoke.mockImplementation(async (command, args) => {
    if (command === 'note_read') {
      return DISPOSSESSED_SOURCE
    }
    if (command === 'note_write') {
      return null
    }
    if (command !== 'db_query') {
      return null
    }
    const sql = String(args['sql'])
    if (sql.includes('group by')) {
      return []
    }
    // Which tags build on #book (Plan 33 B2), as the pass stored it.
    if (sql.includes('"descendants_json"')) {
      const stored = JSON.stringify(bookDescendants)
      return [{ descendants_json: stored, public_descendants_json: stored }]
    }
    if (sql.includes('tag_types')) {
      // The tag's type row — `#book` is typed in this fixture.
      return [
        {
          tag_key: 'book',
          note_path: 'tags/book.md',
          schema_json: bookTypeJson,
          resolved_json: bookTypeJson,
          public_resolved_json: bookTypeJson,
        },
      ]
    }
    if (sql.includes('note_properties')) {
      return propertyRows
    }
    if (sql.includes('"preview"')) {
      // The classic list query (used by the list view and the bulk bar).
      return collectionRows.map((row) => ({ ...row, preview: '' }))
    }
    if (sql.includes('from "tags"')) {
      // The collection base query: notes carrying the routed tag.
      return collectionRows
    }
    return []
  })
})

function Screen(): ReactElement {
  return (
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <RouterProvider initialRoute={{ kind: 'allNotes', filter: { kind: 'tag', tag: 'book' } }}>
        <div style={{ height: '100vh' }}>
          <AllNotesScreen filter={{ kind: 'tag', tag: 'book' }} />
        </div>
      </RouterProvider>
    </QueryClientProvider>
  )
}

describe('Collection flow (fake bridge, no module mocks below the hooks)', () => {
  it('defaults to the table tab and adds a board view from the plus menu', async () => {
    settingsState.allNotesView = 'list'
    const view = await render(<Screen />)

    await expect.element(view.getByRole('tab', { name: 'Table' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'Collection view' }).query()).toBeNull()
    expect(view.getByRole('button', { name: 'Board view' }).query()).toBeNull()

    await view.getByRole('button', { name: 'Add a view' }).click()
    await view.getByRole('menuitem', { name: 'Board' }).click()

    type ViewModesState = { collectionViewModes: Record<string, string> }
    const boardMode = updateSettingsWith.mock.calls.find((call) => {
      const updater = call[0] as ((current: ViewModesState) => Partial<ViewModesState>) | undefined
      if (typeof updater !== 'function') {
        return false
      }
      return updater({ collectionViewModes: {} }).collectionViewModes?.['book'] === 'board'
    })
    expect(boardMode).toBeDefined()
    expect(updateSettings).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('surfaces already-saved views as tabs and selects the stored active id', async () => {
    settingsState.collectionSavedViews = {
      book: [
        {
          id: 'v1',
          name: 'Queue',
          view: 'table',
          sorts: [],
          group: null,
          tableGroup: null,
          match: 'all',
          filters: [],
        },
        {
          id: 'v2',
          name: 'Kanban',
          view: 'board',
          sorts: [],
          group: 'status',
          tableGroup: null,
          match: 'all',
          filters: [],
        },
      ],
    }
    settingsState.collectionActiveViewId = { book: 'v2' }
    settingsState.collectionViewModes = { book: 'board' }
    const view = await render(<Screen />)

    await expect.element(view.getByRole('tab', { name: 'Queue' })).toBeInTheDocument()
    await expect
      .element(view.getByRole('tab', { name: 'Kanban', selected: true }))
      .toBeInTheDocument()
    await view.unmount()
  })

  it('reads the tabs from the type file and writes a new one back into it', async () => {
    bookTypeJson = JSON.stringify({
      properties: JSON.parse(BOOK_SCHEMA_JSON) as unknown[],
      views: [{ id: 'f1', name: 'Reading list', view: 'table' }],
    })
    const view = await render(<Screen />)

    await expect
      .element(view.getByRole('tab', { name: 'Reading list', selected: true }))
      .toBeInTheDocument()

    await view.getByRole('button', { name: 'Add a view' }).click()
    await view.getByRole('menuitem', { name: 'Board' }).click()
    await expect.element(view.getByRole('tab', { name: 'Board' })).toBeInTheDocument()

    // The type's tabs live in its definition note, not in this device's settings.
    await vi.waitFor(() => {
      const write = mockInvoke.mock.calls.find(
        ([command, args]) => command === 'note_write' && args['path'] === 'tags/book.md',
      )
      expect(write).toBeDefined()
      const content = String(write![1]['contents'])
      expect(content).toContain('views:')
      expect(content).toContain('name: Reading list')
      expect(content).toContain('view: board')
    })
    type SavedViewsState = { collectionSavedViews: Record<string, unknown[]> }
    const localWrite = updateSettingsWith.mock.calls.find((call) => {
      const updater = call[0] as
        | ((current: SavedViewsState) => Partial<SavedViewsState>)
        | undefined
      return (
        typeof updater === 'function' &&
        updater({ collectionSavedViews: {} }).collectionSavedViews?.['book'] !== undefined
      )
    })
    expect(localWrite).toBeUndefined()
    await view.unmount()
  })

  it('moves views saved on this device into the type file once', async () => {
    settingsState.collectionSavedViews = {
      book: [
        {
          id: 'v1',
          name: 'Queue',
          view: 'table',
          sorts: [],
          group: null,
          tableGroup: null,
          match: 'all',
          filters: [],
        },
      ],
    }
    const view = await render(<Screen />)

    await expect.element(view.getByRole('tab', { name: 'Queue' })).toBeInTheDocument()
    await vi.waitFor(() => {
      const write = mockInvoke.mock.calls.find(
        ([command, args]) => command === 'note_write' && args['path'] === 'tags/book.md',
      )
      expect(write).toBeDefined()
      expect(String(write![1]['contents'])).toContain('name: Queue')
    })
    await view.unmount()
  })

  it('drops the local copy once the type file holds the views', async () => {
    bookTypeJson = JSON.stringify({
      properties: JSON.parse(BOOK_SCHEMA_JSON) as unknown[],
      views: [{ id: 'v1', name: 'Queue', view: 'table' }],
    })
    settingsState.collectionSavedViews = {
      book: [
        {
          id: 'v1',
          name: 'Queue',
          view: 'table',
          sorts: [],
          group: null,
          tableGroup: null,
          match: 'all',
          filters: [],
        },
      ],
    }
    const view = await render(<Screen />)

    await expect.element(view.getByRole('tab', { name: 'Queue' })).toBeInTheDocument()
    type SavedViewsState = { collectionSavedViews: Record<string, unknown[]> }
    await vi.waitFor(() => {
      const cleared = updateSettingsWith.mock.calls.some((call) => {
        const updater = call[0] as
          | ((current: SavedViewsState) => Partial<SavedViewsState>)
          | undefined
        if (typeof updater !== 'function') {
          return false
        }
        const next = updater({ collectionSavedViews: { book: [{}] } }).collectionSavedViews
        return next !== undefined && !('book' in next)
      })
      expect(cleared).toBe(true)
    })
    expect(
      mockInvoke.mock.calls.some(
        ([command, args]) => command === 'note_write' && args['path'] === 'tags/book.md',
      ),
    ).toBe(false)
    await view.unmount()
  })

  it('has one table on a typed tag: a stored list renders the collection, unoffered', async () => {
    // The global default is 'list' — on a typed tag that must land on the
    // collection table, and the switcher must not offer a second table.
    settingsState.allNotesView = 'list'
    const view = await render(<Screen />)

    await expect.element(view.getByRole('button', { name: 'Sort by Author' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'List view' }).query()).toBeNull()
    await expect.element(view.getByRole('tab', { name: 'Table' })).toBeInTheDocument()
    await view.unmount()
  })

  it('lists the notes of tags that build on this one, with an only-this-tag filter', async () => {
    bookDescendants = ['novel']
    const baseQueryParams = (): unknown[][] =>
      mockInvoke.mock.calls
        .filter(
          ([command, args]) =>
            command === 'db_query' &&
            String(args['sql']).includes('from "tags" as "filter_tags"') &&
            !String(args['sql']).includes('note_properties'),
        )
        .map(([, args]) => args['params'] as unknown[])
    const view = await render(<Screen />)

    const filter = view.getByRole('combobox', { name: 'Tags that build on this one' })
    await expect.element(filter).toHaveTextContent('With #novel')
    await expect.poll(() => baseQueryParams().some((params) => params.includes('novel'))).toBe(true)

    await filter.click()
    mockInvoke.mockClear()
    await view.getByRole('option', { name: 'Only #book' }).click()
    await expect.poll(() => baseQueryParams().length).toBeGreaterThan(0)
    expect(baseQueryParams().every((params) => !params.includes('novel'))).toBe(true)
    await view.unmount()
  })

  it('renders schema columns with stored values from the compiled SQL', async () => {
    const view = await render(<Screen />)

    await expect.element(view.getByRole('button', { name: 'Sort by Author' })).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: 'Sort by Status' })).toBeInTheDocument()
    await expect.element(view.getByText('Le Guin')).toBeInTheDocument()
    await expect.element(view.getByText('to-read')).toBeInTheDocument()
    await view.unmount()
  })

  it('titles the typed tag page and opens the schema dialog from the header gear', async () => {
    const view = await render(<Screen />)

    // The routed tag is the page's own title, and the schema gear sits
    // beside it, no hover needed.
    await expect.element(view.getByRole('heading', { name: 'Book' })).toBeInTheDocument()
    await view.getByRole('button', { name: 'Configure #book' }).click()

    await expect.element(page.getByRole('dialog', { name: 'Book' })).toBeInTheDocument()
    await view.unmount()
  })

  it('lands an inline cell edit as a frontmatter write on disk', async () => {
    const view = await render(<Screen />)
    await expect.element(view.getByText('Le Guin')).toBeInTheDocument()

    await view.getByText('Le Guin').click()
    const input = view.getByRole('textbox', { name: 'Author' })
    await input.fill('Ursula K. Le Guin')
    await userEvent.keyboard('{Enter}')

    // No session is open, so the commit takes the disk path: note_read of the
    // live source, a minimal-diff frontmatter patch, note_write of the result.
    await vi.waitFor(() => {
      const write = mockInvoke.mock.calls.find(([command]) => command === 'note_write')
      expect(write).toBeDefined()
      const [, writeArgs] = write!
      expect(writeArgs['path']).toBe('notes/dispossessed.md')
      expect(writeArgs['generation']).toBe(1)
      const content = String(writeArgs['contents'])
      expect(content).toContain('author: Ursula K. Le Guin')
      // The body survives the patch untouched.
      expect(content).toContain('# The Dispossessed')
      expect(content).toContain('#book')
    })
    await view.unmount()
  })

  it('regroups the board by the persisted Group-by choice', async () => {
    settingsState.collectionViewModes = { book: 'board' }
    settingsState.collectionGroups = { book: 'priority' }
    const view = await render(<Screen />)

    // Lanes now follow Priority: Dispossessed sits in `high`, Dune (no
    // priority) in the unset lane; the Status lanes are gone.
    const high = view.getByRole('region', { name: 'high', exact: true })
    await expect.element(high.getByRole('button', { name: 'The Dispossessed' })).toBeInTheDocument()
    const unset = view.getByRole('region', { name: 'No Priority' })
    await expect.element(unset.getByRole('button', { name: 'Dune' })).toBeInTheDocument()
    expect(view.getByRole('region', { name: 'to-read', exact: true }).query()).toBeNull()
    await view.unmount()
  })

  it('picking a Group-by property persists the per-tag choice', async () => {
    settingsState.collectionViewModes = { book: 'board' }
    const view = await render(<Screen />)
    await expect
      .element(view.getByRole('region', { name: 'to-read', exact: true }))
      .toBeInTheDocument()

    await view.getByRole('combobox', { name: 'Group by' }).click()
    await view.getByRole('option', { name: 'Priority' }).click()

    expect(updateSettingsWith).toHaveBeenCalled()
    const updater = updateSettingsWith.mock.calls[0]?.[0] as (current: {
      collectionGroups: Record<string, string>
    }) => { collectionGroups: Record<string, string> }
    expect(updater({ collectionGroups: {} })).toEqual({
      collectionGroups: { book: 'priority' },
    })
    await view.unmount()
  })

  it('groups the same rows into board lanes and writes a status change', async () => {
    settingsState.collectionViewModes = { book: 'board' }
    const view = await render(<Screen />)

    await expect
      .element(view.getByRole('region', { name: 'to-read', exact: true }))
      .toBeInTheDocument()
    await expect.element(view.getByRole('region', { name: 'No Status' })).toBeInTheDocument()

    // Dune sits in to-read; moving it is one select-editor pick.
    const lane = view.getByRole('region', { name: 'to-read', exact: true })
    await expect.element(lane.getByRole('button', { name: 'Dune' })).toBeInTheDocument()
    await lane.getByRole('button', { name: 'Edit Status' }).click()
    await view.getByRole('option', { name: 'done' }).click()

    await vi.waitFor(() => {
      const write = mockInvoke.mock.calls.find(([command]) => command === 'note_write')
      expect(write).toBeDefined()
      expect(write![1]['path']).toBe('notes/dune.md')
      expect(String(write![1]['contents'])).toContain('status: done')
    })
    await view.unmount()
  })

  it('keeps collection tools on the view bar of the card grid', async () => {
    settingsState.collectionViewModes = { book: 'grid' }
    const view = await render(<Screen />)

    await expect
      .element(view.getByRole('button', { name: 'Filter by property' }))
      .toBeInTheDocument()
    await expect.element(view.getByRole('tab', { name: 'Grid' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'Saved views' }).query()).toBeNull()
    await expect
      .element(view.getByRole('button', { name: 'Collection options' }))
      .toBeInTheDocument()
    expect(view.getByRole('button', { name: 'Import CSV into the collection' }).query()).toBeNull()
    expect(view.getByRole('button', { name: 'Export collection as CSV' }).query()).toBeNull()
    expect(view.getByRole('button', { name: 'Columns' }).query()).toBeNull()
    await expect.element(view.getByRole('heading', { name: 'Book' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'All notes' }).query()).toBeNull()
    await view.unmount()
  })

  it('tucks import and export behind the collection options menu', async () => {
    const view = await render(<Screen />)
    await view.getByRole('button', { name: 'Collection options' }).click()
    await expect.element(view.getByRole('menuitem', { name: 'Import CSV' })).toBeInTheDocument()
    await expect.element(view.getByRole('menuitem', { name: 'Export CSV' })).toBeInTheDocument()
    await view.unmount()
  })
})

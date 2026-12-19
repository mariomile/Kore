import { render } from 'vitest-browser-react'
import { userEvent } from 'vitest/browser'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useEffect, type ReactNode } from 'react'
import type { CommandContext } from '@/lib/commands/types'
import { setIndexProgress } from '@/lib/index-progress'
import { formatBinding, isApplePlatform } from '@/lib/keybindings'
import type { NoteRoute } from '@/routing/route'
import { RouterProvider, useRouter } from '@/routing/router'
import { expectLocatorToHaveCount } from '@/test-utils/expect'
import { CommandPalette } from './command-palette'
import { PaletteProvider, usePalette } from './palette-provider'
import { HYBRID_ADMISSION_DELAY_MS } from '@/lib/hybrid-admission'

const suggestWikiTargets = vi.hoisted(() => vi.fn())
const searchWithFilters = vi.hoisted(() => vi.fn())
const retrieve = vi.hoisted(() => vi.fn())
const readNote = vi.hoisted(() => vi.fn<(path: string) => Promise<string>>())
const openRouteInNewWindow = vi.hoisted(() => vi.fn<(route: NoteRoute) => Promise<boolean>>())
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  hasBridge: () => true,
  suggestWikiTargets,
  searchWithFilters,
  retrieve,
  readNote,
}))
// The preview keeps the stub from the route-content tests: hosting the real
// ProseMirror editor is out of scope here; the preview's data path stays real.
vi.mock('@/editor/markdown-preview', () => ({
  MarkdownPreview: ({ content }: { content: string }) => (
    <div data-testid="markdown-preview">{content}</div>
  ),
}))
vi.mock('@/lib/windows/open-in-new-window', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/windows/open-in-new-window')>()),
  openRouteInNewWindow,
}))
// The model is absent by default: the palette is exactly the lexical surface
// it was before Plan 09 (hybrid mode is additive). The gating tests flip both
// halves of the hybrid opt-in.
const embedReady = vi.hoisted(() => ({ value: false }))
vi.mock('@/lib/use-embed-status', () => ({
  useEmbedStatus: () =>
    embedReady.value ? { status: 'ready', model: 'all-MiniLM-L6-v2' } : { status: 'uninitialized' },
}))
const semanticSetting = vi.hoisted(() => ({ enabled: false }))
const savedSearchesState = vi.hoisted(() => ({
  entries: [] as { id: string; query: string }[],
  updates: [] as unknown[],
}))
vi.mock('@/providers/settings-provider', async () => {
  const { DEFAULT_SETTINGS } = await import('@kore/core')
  return {
    useSettings: () => ({
      settings: {
        ...DEFAULT_SETTINGS,
        semanticSearchEnabled: semanticSetting.enabled,
        dateFormat: 'mdy',
        savedSearches: savedSearchesState.entries,
      },
      updateSettings: (patch: unknown) => {
        savedSearchesState.updates.push(patch)
      },
    }),
  }
})
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'g', generation: 1 } }),
}))
// Register after the core mock is installed so commands see the mocked graph.
const { registerAppCommands } = await import('@/lib/commands/app-commands')
registerAppCommands()

beforeEach(() => {
  embedReady.value = false
  semanticSetting.enabled = false
  savedSearchesState.entries = []
  savedSearchesState.updates = []
  readNote.mockReset().mockResolvedValue('')
  openRouteInNewWindow.mockReset().mockResolvedValue(true)
})

afterEach(() => {
  setIndexProgress(null)
})

function OpenOnMount({ query }: { query: string }) {
  const { openPalette } = usePalette()
  useEffect(() => {
    openPalette(query)
  }, [openPalette, query])
  return null
}

function RouteProbe(): ReactNode {
  const { route } = useRouter()
  return <output data-testid="route">{JSON.stringify(route)}</output>
}

async function renderPalette(query: string, context?: Partial<CommandContext>) {
  const navigate = vi.fn()
  const fullContext: CommandContext = {
    navigate,
    route: () => ({ kind: 'today' }),
    notePath: () => null,
    back: vi.fn(),
    forward: vi.fn(),
    undo: vi.fn(),
    redo: vi.fn(),
    clearScrollState: vi.fn(),
    toggleTheme: vi.fn(),
    toggleSidebar: vi.fn(),
    toggleContextSidebar: vi.fn(),
    toggleFocusMode: vi.fn(),
    newChat: vi.fn(() => 'chat-new'),
    openNoteFind: vi.fn(),
    findNextInNote: vi.fn(),
    findPreviousInNote: vi.fn(),
    switchGraph: vi.fn(),
    toggleAudioMemo: vi.fn(),
    generation: () => 1,
    graphRoot: () => '/g',
    openPalette: vi.fn(),
    openShortcuts: vi.fn(),
    openVaultReplace: vi.fn(),
    openTemplatePicker: vi.fn(),
    openTemplateCreate: vi.fn(),
    enableSemanticSearch: vi.fn(),
    summarizeNote: vi.fn(),
    nextTab: vi.fn(),
    previousTab: vi.fn(),
    closeActiveTab: vi.fn(),
    closePane: vi.fn(),
    focusPane: vi.fn(),
    splitPane: vi.fn(),
    zoomPane: vi.fn(),
    ...context,
  }
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  const view = await render(
    <QueryClientProvider client={client}>
      <RouterProvider>
        <PaletteProvider>
          <OpenOnMount query={query} />
          <CommandPalette context={fullContext} />
          <RouteProbe />
        </PaletteProvider>
      </RouterProvider>
    </QueryClientProvider>,
  )
  return { view, navigate }
}

describe('CommandPalette', () => {
  it('never shows "No results" while the recall feed is still loading', async () => {
    let release!: (value: never[]) => void
    suggestWikiTargets.mockReturnValue(
      new Promise((resolve) => {
        release = resolve
      }),
    )
    const { view } = await renderPalette('')
    expect(view.getByText('No results').query()).toBeNull() // loading ≠ empty
    release([])
    await expect.element(view.getByText('No results')).toBeInTheDocument()
  })

  it('no "No results" while FTS is still answering a non-empty query', async () => {
    suggestWikiTargets.mockResolvedValue([]) // titles answered: nothing
    let release!: (value: never[]) => void
    const pending = new Promise((resolve) => {
      release = resolve
    })
    searchWithFilters.mockImplementation(() => pending)
    const { view } = await renderPalette('rust')
    await vi.waitFor(() => expect(suggestWikiTargets).toHaveBeenCalled())
    expect(view.getByText('No results').query()).toBeNull() // body hits still in flight
    release([])
    await expect.element(view.getByText('No results')).toBeInTheDocument()
  })

  it('while a vault is first read, says "No results yet" and how far the read is', async () => {
    setIndexProgress({ done: 1_280, total: 5_166, worked: 1_280, fromEmpty: true })
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('rust')
    await expect.element(view.getByText('No results yet')).toBeInTheDocument()
    // The footer's corner trades the filter syntax for the read's progress.
    await expect.element(view.getByText('Preparing notes… 1,280 of 5,166')).toBeInTheDocument()
    expect(view.getByText(/"phrase" -word/).query()).toBeNull()
  })

  it('a failed index query shows an error, not "No results"', async () => {
    suggestWikiTargets.mockRejectedValue(new Error('index unavailable'))
    const { view } = await renderPalette('')
    await expect
      .element(view.getByText('Search unavailable — the index didn’t answer.'))
      .toBeInTheDocument()
    expect(view.getByText('No results').query()).toBeNull()
  })

  it('empty query shows the recent-notes recall feed', async () => {
    suggestWikiTargets.mockResolvedValue([
      { target: 'Recent One', path: 'notes/r1.md', title: 'Recent One', alias: null, date: null },
    ])
    const { view } = await renderPalette('')
    await expect.element(view.getByText('Recent One')).toBeInTheDocument()
    await expect.element(view.getByText('Recent', { exact: true })).toBeInTheDocument()
    expect(view.getByText('Commands').query()).toBeNull() // recall feed only (decided)
  })

  it('a typed query shows ranked notes with highlighted snippets and Enter opens the top hit', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([
      {
        path: 'notes/rust.md',
        title: 'Rust Notes',
        snippet: 'about rust things',
        dailyDate: null,
      },
    ])
    const { view } = await renderPalette('rust')
    await expect.element(view.getByText('Rust Notes')).toBeInTheDocument()
    expect(view.getByText('rust', { exact: true }).element().tagName).toBe('MARK')

    await userEvent.keyboard('{Enter}')
    await expect.element(view.getByTestId('route')).toHaveTextContent('notes/rust.md')
    expect(openRouteInNewWindow).not.toHaveBeenCalled()
    expect(view.getByTestId('palette-overlay').query()).toBeNull()
  })

  it('modifier-click navigates in place (no panes mounted) and closes the palette synchronously', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([
      { path: 'notes/rust.md', title: 'Rust Notes', snippet: null, dailyDate: null },
    ])
    const { view } = await renderPalette('rust')
    const result = view.getByText('Rust Notes')

    await result.click({ modifiers: ['ControlOrMeta'] })

    expect(view.getByTestId('palette-overlay').query()).toBeNull()
    await expect.element(view.getByTestId('route')).toHaveTextContent('notes/rust.md')
  })

  it('> filters to commands and Enter runs the selection', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('> toggle theme')
    await expect.element(view.getByText('Toggle theme')).toBeInTheDocument()
    expect(view.getByText('Notes', { exact: true }).query()).toBeNull()
  })

  it('bound commands show keycap hints', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('> go to today')
    const row = view.getByText('Go to today')
    await expect.element(row).toBeInTheDocument()
    const item = row.element().closest('[cmdk-item]')
    for (const key of formatBinding('Mod-d', isApplePlatform())) {
      expect(item?.textContent).toContain(key)
    }
  })

  it('filter tokens run the constrained search and render its rows', async () => {
    suggestWikiTargets.mockClear()
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([
      { path: 'daily/2026-06-08.md', title: '2026-06-08', dailyDate: '2026-06-08', snippet: null },
      { path: 'notes/w.md', title: 'Work log', dailyDate: null, snippet: null },
    ])
    const { view } = await renderPalette('#work is:daily')
    await expect.element(view.getByText('Work log')).toBeInTheDocument()
    // The label renders in the row and again as the preview pane's header.
    await expectLocatorToHaveCount(view.getByText('Mon, June 8th, 2026'), 2)
    expect(searchWithFilters).toHaveBeenCalledWith(
      expect.objectContaining({
        filtered: true,
        filters: expect.objectContaining({ tags: ['work'], dailyOnly: true }),
      }),
    )

    await userEvent.keyboard('{Enter}')
    await expect.element(view.getByTestId('route')).toHaveTextContent('2026-06-08')
  })

  it('shows the Obsidian operators it understood as chips', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('"next quarter" path:CRM/ -draft roadmap')
    const chips = view.getByLabelText('Active search filters')
    await expect.element(chips.getByText('"next quarter"')).toBeInTheDocument()
    await expect.element(chips.getByText('path: CRM/')).toBeInTheDocument()
    await expect.element(chips.getByText('−draft')).toBeInTheDocument()
    expect(searchWithFilters).toHaveBeenCalledWith(
      expect.objectContaining({
        text: 'roadmap',
        filters: expect.objectContaining({
          phrases: ['next quarter'],
          paths: ['CRM/'],
          excludedTerms: ['draft'],
        }),
      }),
    )
  })

  it('stays lexical when the model is ready but semantic search is disabled', async () => {
    embedReady.value = true
    semanticSetting.enabled = false
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockClear().mockResolvedValue([])
    retrieve.mockClear()
    await renderPalette('rust')
    // Disabling must bite immediately, even while the model is still loaded.
    await vi.waitFor(() => expect(searchWithFilters).toHaveBeenCalled())
    expect(retrieve).not.toHaveBeenCalled()
  })

  it('replaces a transient lexical error with successful hybrid results', async () => {
    embedReady.value = true
    semanticSetting.enabled = true
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockRejectedValue(new Error('temporary index failure'))
    retrieve.mockClear().mockResolvedValue([
      {
        path: 'notes/rust.md',
        title: 'Rust Notes',
        score: 0.9,
        snippet: 'borrow checker notes',
        heading: null,
        isPrivate: false,
      },
    ])
    const { view } = await renderPalette('rust')
    await expect.element(view.getByText('Rust Notes')).toBeInTheDocument()
    expect(retrieve).toHaveBeenCalledWith('rust', { mode: 'hybrid' })
    await expect
      .element(view.getByText('Search unavailable — the index didn’t answer.'))
      .not.toBeInTheDocument()
  })

  it('coalesces typed prefixes while showing lexical results before semantic completion', async () => {
    embedReady.value = true
    semanticSetting.enabled = true
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([
      { path: 'notes/text.md', title: 'Immediate text match', dailyDate: null, snippet: null },
    ])
    let complete: ((value: never[]) => void) | undefined
    retrieve.mockReset().mockImplementation(
      () =>
        new Promise((resolve) => {
          complete = resolve
        }),
    )
    const { view } = await renderPalette('')
    const input = view.getByRole('combobox')
    // The palette's admission debounce is a timer, so the typing cadence runs
    // on a fake clock: wall-clock gaps between `fill` round trips (slow on
    // WebKit under CI load) must not decide which prefix gets admitted.
    // A prefix's searches start in the commit of the palette's deferred
    // query, on React's own scheduler. Wait for it on the real clock:
    // `vi.waitFor` would advance the fake one on every poll.
    const realSetTimeout = globalThis.setTimeout
    const searchStarted = async (prefix: string) => {
      const deadline = performance.now() + 5_000
      while (suggestWikiTargets.mock.lastCall?.[0] !== prefix) {
        if (performance.now() > deadline) {
          expect(suggestWikiTargets).toHaveBeenLastCalledWith(prefix, 8, expect.anything())
        }
        await new Promise((resolve) => realSetTimeout(resolve, 10))
      }
    }
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const query = 'performance'
    try {
      for (const prefix of Array.from(query, (_, end) => query.slice(0, end + 1))) {
        await input.fill(prefix)
        // That commit also cancels the previous prefix's admission, so the
        // fake clock moves only once it has landed: on a loaded WebKit runner
        // it can trail `fill` by more than a whole admission window.
        await searchStarted(prefix)
        await vi.advanceTimersByTimeAsync(HYBRID_ADMISSION_DELAY_MS / 2)
      }
      expect(retrieve).not.toHaveBeenCalled()
      await vi.advanceTimersByTimeAsync(HYBRID_ADMISSION_DELAY_MS)
      await vi.waitFor(() => expect(retrieve).toHaveBeenCalled())
      expect(retrieve).toHaveBeenCalledTimes(1)
      expect(retrieve).toHaveBeenLastCalledWith(query, { mode: 'hybrid' })
      // TanStack Query batches renders on a zero-delay timeout: keep ticking
      // the fake clock until the lexical hit is on screen.
      await vi.waitFor(async () => {
        await vi.advanceTimersByTimeAsync(0)
        expect(view.getByText('Immediate text match', { exact: true }).query()).not.toBeNull()
      })
    } finally {
      vi.useRealTimers()
      // Settle the admitted search even on failure: admission is module-wide,
      // and a pending one would stall every later test's hybrid search.
      complete?.([])
    }
  })

  it('admits only the latest query after an active search and cancels queued work on close', async () => {
    embedReady.value = true
    semanticSetting.enabled = true
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    let complete!: (value: never[]) => void
    retrieve.mockReset().mockImplementation(
      () =>
        new Promise((resolve) => {
          complete = resolve
        }),
    )
    const { view } = await renderPalette('first')
    await vi.waitFor(() => expect(retrieve).toHaveBeenCalledTimes(1))
    const input = view.getByRole('combobox')
    await input.fill('obsolete')
    await new Promise((resolve) => setTimeout(resolve, 250))
    await input.fill('latest')
    await new Promise((resolve) => setTimeout(resolve, 250))
    expect(retrieve).toHaveBeenCalledTimes(1)
    complete([])
    await vi.waitFor(() => expect(retrieve).toHaveBeenCalledTimes(2))
    expect(retrieve).toHaveBeenLastCalledWith('latest', { mode: 'hybrid' })
    await input.fill('closed')
    await new Promise((resolve) => setTimeout(resolve, 250))
    await userEvent.keyboard('{Escape}')
    complete([])
    await new Promise((resolve) => setTimeout(resolve, 250))
    expect(retrieve).toHaveBeenCalledTimes(2)
  })

  it('previews the highlighted note and follows arrow-key selection', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([
      { path: 'notes/first.md', title: 'First', dailyDate: null, snippet: null },
      { path: 'notes/second.md', title: 'Second', dailyDate: null, snippet: null },
    ])
    readNote.mockImplementation(async (path) =>
      path === 'notes/first.md' ? '# First\n\nfirst body\n' : '# Second\n\nsecond body\n',
    )
    const { view } = await renderPalette('note')
    await expect.element(view.getByText('First', { exact: true })).toBeInTheDocument()

    // cmdk highlights the top hit; its content renders in the preview pane.
    const preview = view.getByTestId('markdown-preview')
    await expect.element(preview).toHaveTextContent('first body')

    await userEvent.keyboard('{ArrowDown}')
    await expect.element(view.getByTestId('markdown-preview')).toHaveTextContent('second body')
    expect(readNote).toHaveBeenCalledWith('notes/first.md')
    expect(readNote).toHaveBeenCalledWith('notes/second.md')
  })

  it('frontmatter never reaches the preview', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([
      { path: 'notes/pinned.md', title: 'Pinned', dailyDate: null, snippet: null },
    ])
    readNote.mockResolvedValue('---\npinned: true\n---\n# Pinned\n\nbody\n')
    const { view } = await renderPalette('pinned')
    const preview = view.getByTestId('markdown-preview')
    await expect.element(preview).toHaveTextContent('body')
    expect(preview.element().textContent).not.toContain('pinned: true')
  })

  it('a daily note without a file yet previews as Empty under its day label', async () => {
    suggestWikiTargets.mockResolvedValue([
      { target: '2026-06-16', path: null, title: '2026-06-16', alias: null, date: '2026-06-16' },
    ])
    searchWithFilters.mockResolvedValue([])
    readNote.mockRejectedValue({ kind: 'notFound', message: 'no such note' })
    const { view } = await renderPalette('2026-06-16')
    const preview = view.getByTestId('palette-preview')
    await expect.element(preview).toHaveTextContent('Empty')
    expect(preview.element().textContent).toContain('Tue, June 16th, 2026')
  })

  it('a query matching only commands still highlights one, so Enter runs it', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const toggleTheme = vi.fn()
    const { view } = await renderPalette('toggle theme', { toggleTheme })
    await expect.element(view.getByText('Toggle theme')).toBeInTheDocument()

    await userEvent.keyboard('{Enter}')
    await vi.waitFor(() => expect(toggleTheme).toHaveBeenCalled())
  })

  it('> command mode renders the single column without a preview pane', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('> toggle theme')
    await expect.element(view.getByText('Toggle theme')).toBeInTheDocument()
    expect(view.getByTestId('palette-preview').query()).toBeNull()
    expect(view.getByText('No note selected').query()).toBeNull()
  })

  it('a daily suggestion renders its day label and opens the daily route', async () => {
    suggestWikiTargets.mockResolvedValue([
      {
        target: '2026-06-09',
        path: 'daily/2026-06-09.md',
        title: '2026-06-09',
        alias: null,
        date: '2026-06-09',
      },
    ])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('2026-06-09')
    // The label renders in the row and again as the preview pane's header.
    await expectLocatorToHaveCount(view.getByText('Tue, June 9th, 2026'), 2)

    await userEvent.keyboard('{Enter}')
    await expect.element(view.getByTestId('route')).toHaveTextContent('2026-06-09')
  })

  it('offers saving a filtered query and stores it in the settings document', async () => {
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('#book is:pinned')

    await view.getByText('Save search “#book is:pinned”').click()
    expect(savedSearchesState.updates).toEqual([
      {
        savedSearches: [expect.objectContaining({ query: '#book is:pinned' })],
      },
    ])
  })

  it('lists saved searches on the empty palette and recall fills the query', async () => {
    savedSearchesState.entries = [{ id: 's1', query: '#book is:pinned' }]
    suggestWikiTargets.mockResolvedValue([])
    searchWithFilters.mockResolvedValue([])
    const { view } = await renderPalette('')

    await view.getByText('#book is:pinned').click()
    // Recall types the query for you: the palette stays open with it filled.
    await expect
      .element(view.getByPlaceholder('Search notes, or > for commands…'))
      .toHaveValue('#book is:pinned')
  })

  it('removes a saved search from its row without selecting it', async () => {
    savedSearchesState.entries = [{ id: 's1', query: '#book is:pinned' }]
    suggestWikiTargets.mockResolvedValue([])
    const { view } = await renderPalette('')

    await view.getByLabelText('Remove saved search “#book is:pinned”').click()
    expect(savedSearchesState.updates).toEqual([{ savedSearches: [] }])
    // Removal must not also run the row: the input stays empty.
    await expect.element(view.getByPlaceholder('Search notes, or > for commands…')).toHaveValue('')
  })
})

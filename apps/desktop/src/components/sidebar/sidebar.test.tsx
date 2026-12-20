import { render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import {
  DEFAULT_SETTINGS,
  untitledNotePath,
  buildFolderTree,
  buildTagTree,
  type FolderTreeFolder,
  type GraphInfo,
  type PinnedNote,
  type Settings,
  type TagTreeNode,
} from '@kore/core'
import type { CommandContext } from '@/lib/commands/types'
import type { Route } from '@/routing/route'
import type { ReactElement } from 'react'
import { TooltipProvider } from '@/components/ui/tooltip'
import { UpdateProvider } from '@/providers/update-provider'
import { RouterProvider, useRouter } from '@/routing/router'
import { expectLocatorToHaveCount } from '@/test-utils/expect'

const getPinnedNotes = vi.hoisted(() => vi.fn<() => Promise<PinnedNote[]>>(async () => []))
const openConversation = vi.hoisted(() => vi.fn(async () => {}))
const deleteConversation = vi.hoisted(() => vi.fn(async () => {}))
const newChat = vi.hoisted(() => vi.fn(() => 'chat-new'))
const getTagTree = vi.hoisted(() => vi.fn<() => Promise<TagTreeNode[]>>(async () => []))
const listTagTypes = vi.hoisted(() =>
  vi.fn<
    () => Promise<
      {
        tagKey: string
        notePath: string
        type: { properties: []; folder?: string; icon?: string }
      }[]
    >
  >(async () => []),
)
const getFolderTree = vi.hoisted(() =>
  vi.fn<() => Promise<FolderTreeFolder>>(async () => ({
    path: '',
    name: '',
    folders: [],
    notes: [],
    noteCount: 0,
  })),
)
const revealItemInDir = vi.hoisted(() => vi.fn<(path: string) => Promise<void>>(async () => {}))
const openRecent = vi.hoisted(() => vi.fn())
const pickAndOpen = vi.hoisted(() => vi.fn())
const chooseGraph = vi.hoisted(() => vi.fn())
interface NativeContextMenuItemForTest {
  text: string
  action: () => void
}

interface NativeContextMenuOptionsForTest {
  items: NativeContextMenuItemForTest[]
}

const openNativeContextMenu = vi.hoisted(() =>
  vi.fn(async (options: NativeContextMenuOptionsForTest) => {
    options.items[0]?.action()
  }),
)
const unpinNote = vi.hoisted(() => vi.fn(async () => {}))
const updateSettingsWith = vi.hoisted(() =>
  vi.fn<(updater: (current: Settings) => Partial<Settings>) => void>(),
)

const trafficLights = vi.hoisted(() => ({ inset: false }))
vi.mock('@/lib/use-macos-traffic-light-inset', () => ({
  useMacosTrafficLightInset: () => trafficLights.inset,
}))

vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  hasBridge: () => true,
  getPinnedNotes,
  getTagTree,
  listTagTypes,
  getFolderTree,
  vaultScanStats: async () => ({ notes: 50, attachments: 0, skipped: 0 }),
}))
vi.mock('@/providers/chat-provider', () => ({
  useOptionalChatSession: () => null,
  useChatSession: () => ({
    activeConversationId: 'active-conversation',
    openConversation,
    deleteConversation,
    newChat,
  }),
}))
vi.mock('@tauri-apps/plugin-opener', () => ({ revealItemInDir }))
vi.mock('@/lib/native-menu/context-menu', () => ({ openNativeContextMenu }))
// Null by default (no panes, as in the note window); a test mounts a stand-in
// to see a nav row open beside the focused page.
const panesStub = vi.hoisted(() => ({
  value: null as null | { activePane: { id: string }; openInPane: ReturnType<typeof vi.fn> },
}))
vi.mock('@/providers/panes-provider', async (importOriginal) => {
  const actual = await importOriginal<typeof import('@/providers/panes-provider')>()
  return {
    ...actual,
    useOptionalPanes: () => panesStub.value ?? actual.useOptionalPanes(),
  }
})
vi.mock('@/lib/note-pin', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/note-pin')>()),
  unpinNote,
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    graph: GRAPH,
    indexGeneration: 1,
    recents: [
      { root: '/notes', name: 'Notes', openedMs: 2 },
      {
        root: '/Users/mario/Library/Mobile Documents/iCloud~app~kore/Documents/Work',
        name: 'Work',
        openedMs: 1,
      },
    ],
    indexing: false,
    openRecent,
    pickAndOpen,
    chooseGraph,
  }),
}))
// The shelf order the rail renders — a test flips it to assert the stored
// arrangement drives the stack.
const sidebarSections = vi.hoisted(() => ({
  order: ['pinned', 'folders', 'types', 'tags', 'library'],
  nav: ['daily', 'allNotes', 'tasks', 'chat', 'graph'],
  hidden: [] as string[],
}))
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: {
      dateFormat: 'mdy',
      graphColors: {},
      collectionSorts: {},
      sidebarSections: sidebarSections.order,
      sidebarNav: sidebarSections.nav,
      hiddenSidebarItems: sidebarSections.hidden,
    },
    updateSettings: () => {},
    updateSettingsWith,
  }),
}))
vi.mock('@/providers/sync-provider', () => ({
  useSync: () => ({
    backup: { phase: 'disconnected' },
    connectNewRepo: async () => {},
    connectExistingRepo: async () => 'connected',
    disconnectGraph: async () => {},
    signOut: async () => {},
    backUpNow: async () => {},
    confirmDeletions: async () => {},
  }),
}))

const audioMemo = vi.hoisted(() => ({
  phase: 'idle' as const,
  elapsedMs: 0,
  stream: null,
  available: true,
  unavailableReason: null as string | null,
  error: null,
  canRetry: false,
  toggle: vi.fn(),
  cancel: vi.fn(),
  retry: vi.fn(),
  discard: vi.fn(),
}))
vi.mock('@/providers/audio-memo-provider', () => ({
  useAudioMemo: () => audioMemo,
}))

const GRAPH: GraphInfo = { root: '/notes', name: 'Notes', generation: 1 }

// Import after the core mock so the command registry sees the mocked module.
const { Sidebar } = await import('./sidebar')
const { registerAppCommands } = await import('@/lib/commands/app-commands')
registerAppCommands()

beforeEach(() => {
  trafficLights.inset = false
  // Shelf disclosure state persists in sessionStorage: reset it per test.
  window.sessionStorage.clear()
  // The hoisted mock is shared module state — restore it so mic-related cases
  // can't inherit mutations from earlier tests.
  getPinnedNotes.mockReset().mockResolvedValue([])
  openConversation.mockClear()
  deleteConversation.mockClear()
  newChat.mockClear()
  getTagTree.mockReset().mockResolvedValue([])
  getFolderTree.mockReset().mockResolvedValue(buildFolderTree([]))
  sidebarSections.order = ['pinned', 'folders', 'types', 'tags', 'library']
  listTagTypes.mockReset().mockResolvedValue([])
  sidebarSections.nav = ['daily', 'allNotes', 'tasks', 'chat', 'graph']
  sidebarSections.hidden = []
  updateSettingsWith.mockClear()
  audioMemo.available = true
  audioMemo.unavailableReason = null
  audioMemo.toggle.mockReset()
  revealItemInDir.mockClear()
  openRecent.mockClear()
  pickAndOpen.mockClear()
  chooseGraph.mockClear()
  openNativeContextMenu.mockClear()
  panesStub.value = null
  unpinNote.mockClear()
})

/**
 * Shelf rows navigate through the live router (like the pinned rows), not
 * the command context: this exposes the routed kind so those clicks can be
 * asserted.
 */
function RouteProbe(): ReactElement {
  const { route } = useRouter()
  const tag = route.kind === 'allNotes' && route.filter.kind === 'tag' ? route.filter.tag : null
  return (
    <div data-testid="route-probe">
      {route.kind}
      {tag === null ? '' : `:${tag}`}
    </div>
  )
}

async function renderSidebar(overrides?: Partial<CommandContext>, initialRoute?: Route) {
  const navigate = vi.fn()
  const openPalette = vi.fn()
  const context: CommandContext = {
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
    graphRoot: () => '/notes',
    openPalette,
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
    ...overrides,
  }
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  // The app constrains the sidebar to its rail width; without it the graph
  // menu's anchor spans the viewport and popper pushes the submenu off-screen.
  const view = await render(
    <div style={{ width: 260, height: 560 }}>
      <TooltipProvider>
        <QueryClientProvider client={client}>
          <UpdateProvider autoCheck={false}>
            <RouterProvider initialRoute={initialRoute}>
              <Sidebar graph={GRAPH} context={context} />
              <RouteProbe />
            </RouterProvider>
          </UpdateProvider>
        </QueryClientProvider>
      </TooltipProvider>
    </div>,
  )
  return { view, navigate, openPalette, context }
}

describe('Sidebar', () => {
  it('opens a nav page beside the focused one on ⌘-click and from its menu', async () => {
    const openInPane = vi.fn()
    panesStub.value = { activePane: { id: 'pane-1' }, openInPane }
    const { view, navigate } = await renderSidebar()
    const chat = view.getByRole('button', { name: 'Chat', exact: true })

    await chat.click({ modifiers: ['ControlOrMeta'] })
    expect(openInPane).toHaveBeenCalledWith({ kind: 'chat' }, { from: 'pane-1' })
    expect(navigate).not.toHaveBeenCalled()

    // The menu leads with the split (the stub runs the first item).
    await chat.click({ button: 'right' })
    await vi.waitFor(() => expect(openInPane).toHaveBeenCalledTimes(2))
    expect(openNativeContextMenu.mock.calls.at(-1)![0].items[0]!.text).toBe('Open to the Right')

    // A plain click still just navigates.
    await chat.click()
    expect(navigate).toHaveBeenCalledWith({ kind: 'chat' })
    expect(openInPane).toHaveBeenCalledTimes(2)
  })

  it('lists tags with counts and opens the tag page', async () => {
    getTagTree.mockResolvedValue(
      buildTagTree([
        { key: 'book', tag: 'book', count: 3 },
        { key: 'person', tag: 'person', count: 1 },
      ]),
    )
    const { view } = await renderSidebar()

    const tagRow = view.getByRole('button', { name: /Book\s*3/i })
    await expect.element(tagRow).toBeVisible()
    await expect.element(view.getByRole('button', { name: /Person\s*1/i })).toBeVisible()

    // Navigation happens through the live router: the routed tag is the
    // tag's own page, so its row carries the highlight and the All notes
    // nav row stays quiet.
    await tagRow.click()
    await expect.element(view.getByTestId('route-probe')).toHaveTextContent('allNotes')
    await expect
      .element(view.getByRole('button', { name: /all notes/i }))
      .not.toHaveAttribute('aria-current')
  })

  it('nests tags on `/`, expands a parent, and opens a child by its full tag', async () => {
    getTagTree.mockResolvedValue(
      buildTagTree([
        { key: 'domain', tag: 'domain', count: 5 },
        { key: 'domain/ai', tag: 'domain/ai', count: 3 },
        { key: 'domain/design', tag: 'domain/design', count: 2 },
        { key: 'book', tag: 'book', count: 1 },
      ]),
    )
    const { view } = await renderSidebar()

    await expect.element(view.getByRole('button', { name: /^Domain\s*5$/ })).toBeVisible()
    // Collapsed by default: children stay out of the rail.
    await expectLocatorToHaveCount(view.getByRole('button', { name: /^Ai\s*3$/ }), 0)

    await view.getByRole('button', { name: 'Expand #domain' }).click()
    const child = view.getByRole('button', { name: /^Ai\s*3$/ })
    await expect.element(child).toBeVisible()
    await expect.element(view.getByRole('button', { name: /^Design\s*2$/ })).toBeVisible()

    await child.click()
    await expect.element(view.getByTestId('route-probe')).toHaveTextContent('allNotes:domain/ai')
  })

  it('stacks the shelves in the stored order', async () => {
    getPinnedNotes.mockResolvedValue([
      { path: 'notes/roadmap.md', title: 'Roadmap', dailyDate: null },
    ])
    getTagTree.mockResolvedValue(buildTagTree([{ key: 'book', tag: 'book', count: 3 }]))
    sidebarSections.order = ['tags', 'pinned', 'folders']
    const { view } = await renderSidebar()

    await expect.element(view.getByRole('button', { name: /Book\s*3/i })).toBeVisible()
    const shelves = [...view.container.querySelectorAll('section[aria-label]')].map((section) =>
      section.getAttribute('aria-label'),
    )
    // The vault has no folders of its own here, so Folders renders nothing
    // while still holding its place in the stored order.
    expect(shelves).toEqual(['Tags', 'Pinned'])
  })

  it('hides the Tags section while the graph has no tags', async () => {
    const { view } = await renderSidebar()
    await vi.waitFor(() => expect(getTagTree).toHaveBeenCalled())
    expect(view.container.querySelector('[aria-label="Types"]')).toBeNull()
    expect(view.container.querySelector('[aria-label="Tags"]')).toBeNull()
  })

  it('shows configured tags on their own Types shelf, apart from plain tags', async () => {
    getTagTree.mockResolvedValue(
      buildTagTree([
        { key: 'type', tag: 'type', count: 4 },
        { key: 'type/project', tag: 'type/project', count: 4 },
        { key: 'book', tag: 'book', count: 3 },
      ]),
    )
    listTagTypes.mockResolvedValue([
      { tagKey: 'type/project', notePath: 'tags/type/project.md', type: { properties: [] } },
    ])
    const { view } = await renderSidebar()

    const types = view.getByRole('region', { name: 'Types' })
    const tags = view.getByRole('region', { name: 'Tags' })
    await expect.element(types.getByRole('button', { name: /^Project\s*4$/ })).toBeVisible()
    await expect.element(tags.getByRole('button', { name: /^Book\s*3$/ })).toBeVisible()
    await expectLocatorToHaveCount(tags.getByRole('button', { name: /^Project\s*4$/ }), 0)
    // `type` only parented the configured tag, so it does not linger as an empty wrapper.
    await expectLocatorToHaveCount(tags.getByRole('button', { name: /^Type\s*4$/ }), 0)

    await types.getByRole('button', { name: /^Project\s*4$/ }).click()
    await expect.element(view.getByTestId('route-probe')).toHaveTextContent('allNotes:type/project')
  })

  it('keeps types flat: a sub-tag of a type is listed on Tags under its full path', async () => {
    getTagTree.mockResolvedValue(
      buildTagTree([
        { key: 'book', tag: 'book', count: 5 },
        { key: 'book/sci-fi', tag: 'book/sci-fi', count: 2 },
        { key: 'idea', tag: 'idea', count: 1 },
      ]),
    )
    listTagTypes.mockResolvedValue([
      { tagKey: 'book', notePath: 'tags/book.md', type: { properties: [] } },
    ])
    const { view } = await renderSidebar()

    const types = view.getByRole('region', { name: 'Types' })
    await expect.element(types.getByRole('button', { name: /^Book\s*5$/ })).toBeVisible()
    expect(types.getByRole('button', { name: 'Expand #book' }).query()).toBeNull()
    const tags = view.getByRole('region', { name: 'Tags' })
    await expect.element(tags.getByRole('button', { name: /^Book\/sci-fi\s*2$/i })).toBeVisible()
  })

  it('filters the Tags shelf from its header search, opening the parents of a match', async () => {
    getTagTree.mockResolvedValue(
      buildTagTree([
        { key: 'area', tag: 'area', count: 3 },
        { key: 'area/health', tag: 'area/health', count: 2 },
        { key: 'idea', tag: 'idea', count: 1 },
      ]),
    )
    const { view } = await renderSidebar()
    const tags = view.getByRole('region', { name: 'Tags' })
    await expectLocatorToHaveCount(view.getByRole('searchbox', { name: 'Filter tags' }), 0)

    await view.getByRole('button', { name: 'Search Tags' }).click()
    await view.getByRole('searchbox', { name: 'Filter tags' }).fill('heal')
    await expect.element(tags.getByRole('button', { name: /^Health\s*2$/ })).toBeVisible()
    await expectLocatorToHaveCount(tags.getByRole('button', { name: /^Idea\s*1$/ }), 0)

    await view.getByRole('searchbox', { name: 'Filter tags' }).fill('zzz')
    await expect.element(view.getByText('No tag matches')).toBeVisible()
  })

  it('keeps a directly used unconfigured parent on Tags when its configured child moves to Types', async () => {
    getTagTree.mockResolvedValue(
      buildTagTree([
        { key: 'work', tag: 'work', count: 5, direct: true },
        { key: 'work/project', tag: 'work/project', count: 2, direct: true },
        { key: 'work/project/active', tag: 'work/project/active', count: 1, direct: true },
      ]),
    )
    listTagTypes.mockResolvedValue([
      { tagKey: 'work/project', notePath: 'tags/work/project.md', type: { properties: [] } },
    ])
    const { view } = await renderSidebar()

    const types = view.getByRole('region', { name: 'Types' })
    const tags = view.getByRole('region', { name: 'Tags' })
    await expect.element(types.getByRole('button', { name: /^Project\s*2$/ })).toBeVisible()
    await expect.element(tags.getByRole('button', { name: /^Work\s*5$/ })).toBeVisible()
  })

  it('browses the vault by folder and opens a note from the tree', async () => {
    getFolderTree.mockResolvedValue(
      buildFolderTree([
        { path: 'Active/Projects/Kore/Roadmap.md', title: 'Roadmap' },
        { path: 'Active/Weekly.md', title: 'Weekly' },
      ]),
    )
    const { view } = await renderSidebar()

    const active = view.getByRole('button', { name: 'Expand Active' })
    await expect.element(active).toHaveAttribute('aria-expanded', 'false')
    await active.click()
    await view.getByRole('button', { name: 'Expand Projects' }).click()
    await view.getByRole('button', { name: 'Expand Kore' }).click()
    await view.getByRole('button', { name: 'Roadmap' }).click()

    await expect.element(view.getByTestId('route-probe')).toHaveTextContent('note')
    await expect
      .element(view.getByRole('button', { name: 'Roadmap' }))
      .toHaveAttribute('aria-current', 'page')
  })

  it('filters the folder tree by name, opening the parents of each match', async () => {
    getFolderTree.mockResolvedValue(
      buildFolderTree([
        { path: 'CRM/People/Ada.md', title: 'Ada' },
        { path: 'Active/Projects/Kore/Roadmap.md', title: 'Roadmap' },
      ]),
    )
    const { view } = await renderSidebar()
    await expect.element(view.getByRole('button', { name: 'Expand CRM' })).toBeVisible()
    // The field stays hidden until the section header's magnifier asks for it.
    await expectLocatorToHaveCount(view.getByRole('searchbox', { name: 'Filter folders' }), 0)
    await view.getByRole('button', { name: 'Search Folders' }).click()

    await view.getByRole('searchbox', { name: 'Filter folders' }).fill('peo')
    await expect.element(view.getByRole('button', { name: /^People/ })).toBeVisible()
    await expectLocatorToHaveCount(view.getByRole('button', { name: 'Expand Active' }), 0)

    await view.getByRole('searchbox', { name: 'Filter folders' }).fill('zzz')
    await expect.element(view.getByText('No folder matches')).toBeVisible()

    // Esc on an empty field puts the header back the way it was.
    await view.getByRole('searchbox', { name: 'Filter folders' }).fill('')
    await userEvent.keyboard('{Escape}')
    await expectLocatorToHaveCount(view.getByRole('searchbox', { name: 'Filter folders' }), 0)
  })

  it('shows the type icon on a folder linked to a type', async () => {
    getFolderTree.mockResolvedValue(buildFolderTree([{ path: 'CRM/People/Ada.md', title: 'Ada' }]))
    listTagTypes.mockResolvedValue([
      {
        tagKey: 'type/person',
        notePath: 'tags/type/person.md',
        type: { properties: [], folder: 'CRM', icon: '👤' },
      },
    ])
    const { view } = await renderSidebar()
    const row = view.getByRole('button', { name: 'Expand CRM' })
    await expect.element(row).toBeVisible()
    await vi.waitFor(() => expect(row.element().closest('li')?.textContent).toContain('👤'))
  })

  it("opens a folder's page from its name, and caps a long folder's rows", async () => {
    getFolderTree.mockResolvedValue(
      buildFolderTree(
        Array.from({ length: 52 }, (_, index) => ({
          path: `CRM/People/Person ${index}.md`,
          title: `Person ${index}`,
        })),
      ),
    )
    const { view } = await renderSidebar()

    await view.getByRole('button', { name: 'Expand CRM' }).click()
    await view.getByRole('button', { name: 'Expand People' }).click()
    await expect.element(view.getByRole('button', { name: 'Person 49', exact: true })).toBeVisible()
    await expectLocatorToHaveCount(view.getByRole('button', { name: /^Person \d+$/ }), 50)

    await view.getByRole('button', { name: 'Show all 52' }).click()
    await expect.element(view.getByTestId('route-probe')).toHaveTextContent('allNotes')
    await expect
      .element(view.getByRole('button', { name: /People\s*52/ }))
      .toHaveAttribute('aria-current', 'page')
  })

  it("hides the Folders section for a vault that only uses Kore's own folders", async () => {
    getFolderTree.mockResolvedValue(buildFolderTree([{ path: 'notes/idea.md', title: 'Idea' }]))
    const { view } = await renderSidebar()
    await vi.waitFor(() => expect(getFolderTree).toHaveBeenCalled())
    expect(view.container.querySelector('[aria-label="Folders"]')).toBeNull()
  })

  it('nav rows navigate, with Daily notes always re-anchoring to today', async () => {
    const { view, navigate } = await renderSidebar(undefined, { kind: 'settings' })

    // The Daily row shares the ⌘D capture command: omitting
    // `restoreSurface` makes even an off-surface return discard the
    // stream's saved position and re-anchor on today.
    await view.getByRole('button', { name: /daily notes/i }).click()
    await vi.waitFor(() =>
      expect(navigate).toHaveBeenCalledWith({ kind: 'today' }, { focusEditor: true }),
    )

    await view.getByRole('button', { name: /settings/i }).click()
    await vi.waitFor(() => expect(navigate).toHaveBeenCalledWith({ kind: 'settings' }))

    await view.getByRole('button', { name: /chat/i }).click()
    await vi.waitFor(() => expect(navigate).toHaveBeenCalledWith({ kind: 'chat' }))
  })

  it('All notes stays active while a fresh untitled note is open', async () => {
    const { view } = await renderSidebar(undefined, { kind: 'note', path: untitledNotePath() })
    await expect
      .element(view.getByRole('button', { name: /all notes/i }))
      .toHaveAttribute('aria-current', 'page')
  })

  it('All notes stays active while editing a slug-named note', async () => {
    const { view } = await renderSidebar(undefined, { kind: 'note', path: 'notes/meeting.md' })
    await expect
      .element(view.getByRole('button', { name: /all notes/i }))
      .toHaveAttribute('aria-current', 'page')
  })

  it('All notes goes quiet on a routed tag — that is the tag page, not All', async () => {
    const { view } = await renderSidebar(undefined, {
      kind: 'allNotes',
      filter: { kind: 'tag', tag: 'book' },
    })
    await expect
      .element(view.getByRole('button', { name: /all notes/i }))
      .not.toHaveAttribute('aria-current')
  })

  it('the search field opens the palette', async () => {
    const { view, openPalette } = await renderSidebar()
    await view.getByRole('button', { name: 'Search' }).click()
    expect(openPalette).toHaveBeenCalled()
  })

  it('starts the search field past the macOS traffic lights only while they show', async () => {
    const { view } = await renderSidebar()
    const search = view.getByRole('button', { name: 'Search' })
    const sidebarLeft = view.container.getBoundingClientRect().left
    expect(search.element().getBoundingClientRect().left - sidebarLeft).toBe(10)
    await view.unmount()

    trafficLights.inset = true
    const lit = await renderSidebar()
    const litSearch = lit.view.getByRole('button', { name: 'Search' })
    const litLeft = lit.view.container.getBoundingClientRect().left
    // 84pt: past the three lights (they end at 75pt) plus one light-gap.
    expect(litSearch.element().getBoundingClientRect().left - litLeft).toBe(84)
  })

  it('has no Terminal or Agents row: the terminal opens as a tab from "+"', async () => {
    const { view } = await renderSidebar()
    await expect.element(view.getByRole('button', { name: /graph/i })).toBeVisible()
    expect(view.getByRole('button', { name: /terminal/i }).query()).toBeNull()
    expect(view.getByRole('button', { name: /^agents$/i }).query()).toBeNull()
  })

  it('lists the nav rows in the stored order, leaving hidden ones out', async () => {
    sidebarSections.nav = ['graph', 'daily', 'allNotes', 'tasks']
    sidebarSections.hidden = ['tasks']
    const { view } = await renderSidebar()
    await expect.element(view.getByRole('button', { name: /graph/i })).toBeVisible()
    const rows = [...view.container.querySelectorAll('[data-sidebar-nav]')].map((row) =>
      row.getAttribute('data-sidebar-nav'),
    )
    expect(rows).toEqual(['graph', 'daily', 'allNotes'])

    // The way back: the hidden line at the foot of the shelves.
    await view.getByRole('button', { name: '1 hidden item' }).click()
    await page.getByRole('menuitem', { name: 'Show Tasks' }).click()
    const update = updateSettingsWith.mock.lastCall?.[0]
    expect(update?.({ ...DEFAULT_SETTINGS, hiddenSidebarItems: ['tasks'] })).toEqual({
      hiddenSidebarItems: [],
    })
  })

  it('moves a shelf from its header menu', async () => {
    getPinnedNotes.mockResolvedValue([
      { path: 'notes/roadmap.md', title: 'Roadmap', dailyDate: null },
    ])
    getTagTree.mockResolvedValue(buildTagTree([{ key: 'book', tag: 'book', count: 3 }]))
    const { view } = await renderSidebar()
    await expect.element(view.getByRole('button', { name: /Book\s*3/i })).toBeVisible()

    await view.getByRole('button', { name: 'Tags options' }).click()
    // One step up passes the Pinned shelf right above it.
    await page.getByRole('menuitem', { name: 'Move up' }).click()
    const update = updateSettingsWith.mock.lastCall?.[0]
    expect(update?.(DEFAULT_SETTINGS)).toEqual({
      sidebarSections: ['tags', 'folders', 'types', 'pinned', 'library'],
    })
  })

  it('the mic button starts an audio memo', async () => {
    const { view } = await renderSidebar()
    await view.getByRole('button', { name: /record audio memo/i }).click()
    expect(audioMemo.toggle).toHaveBeenCalled()
  })

  it('the mic button disables (without vanishing) when no provider can transcribe', async () => {
    audioMemo.available = false
    audioMemo.unavailableReason = 'Add an OpenAI or Gemini model in Settings to record audio memos'
    const { view } = await renderSidebar()
    const micButton = view.getByRole('button', { name: /record audio memo/i })
    await expect.element(micButton).toHaveAttribute('aria-disabled', 'true')
    // `aria-disabled` fails Playwright's enabled actionability check, but the
    // element still receives real clicks — force past the check.
    await micButton.click({ force: true })
    expect(audioMemo.toggle).not.toHaveBeenCalled()
  })

  it('pinned notes render their own section', async () => {
    getPinnedNotes.mockResolvedValue([
      { path: 'notes/roadmap.md', title: 'Roadmap', dailyDate: null },
    ])
    const { view } = await renderSidebar()

    const pinnedSection = view.getByRole('region', { name: /^pinned$/i })
    await expect.element(pinnedSection).toHaveTextContent('Roadmap')
    await expectLocatorToHaveCount(view.getByRole('button', { name: 'Roadmap' }), 1)

    const roadmap = pinnedSection.getByRole('button', { name: 'Roadmap' })
    await expect.element(roadmap).toBeInTheDocument()
    const roadmapPreview = roadmap.element().firstElementChild
    expect(roadmapPreview?.getAttribute('class')).toContain('hover:bg-surface-hover')
    expect(roadmapPreview?.getAttribute('class')).toContain('hover:text-text')
    await roadmap.click()
    await expect.element(roadmap).toHaveAttribute('aria-current', 'page')
  })

  it('modifier-click navigates to a pinned note in place (no panes mounted)', async () => {
    getPinnedNotes.mockResolvedValue([
      { path: 'notes/roadmap.md', title: 'Roadmap', dailyDate: null },
    ])
    const { view } = await renderSidebar()
    const roadmap = view.getByRole('button', { name: 'Roadmap' })

    await roadmap.click({ modifiers: ['ControlOrMeta'] })

    await expect.element(view.getByTestId('route-probe')).toHaveTextContent('note')
  })

  it('renders wiki links in pinned note titles as display text', async () => {
    getPinnedNotes.mockResolvedValue([
      { path: 'notes/meeting.md', title: 'Meeting with [[Ada Lovelace|Ada]]', dailyDate: null },
    ])
    const { view } = await renderSidebar()

    const pinnedSection = view.getByRole('region', { name: /^pinned$/i })
    await expect.element(pinnedSection).toHaveTextContent('Meeting with Ada')
    expect(pinnedSection.element().textContent).not.toContain('[[Ada Lovelace|Ada]]')
    await expect.element(view.getByRole('button', { name: 'Meeting with Ada' })).toBeInTheDocument()
  })

  it('All notes is inactive while the active note is pinned', async () => {
    getPinnedNotes.mockResolvedValue([
      { path: 'notes/roadmap.md', title: 'Roadmap', dailyDate: null },
    ])
    const { view } = await renderSidebar(undefined, { kind: 'note', path: 'notes/roadmap.md' })

    const roadmap = view.getByRole('button', { name: 'Roadmap' })
    await expect.element(roadmap).toHaveAttribute('aria-current', 'page')
    await expect
      .element(view.getByRole('button', { name: /all notes/i }))
      .not.toHaveAttribute('aria-current')
  })

  it('the pinned section is hidden while nothing is pinned', async () => {
    getPinnedNotes.mockResolvedValue([])
    const { view } = await renderSidebar()
    await vi.waitFor(() => expect(getPinnedNotes).toHaveBeenCalled())
    expect(view.getByRole('region', { name: /^pinned$/i }).query()).toBeNull()
  })

  it('right-click unpins a pinned row through the native context menu', async () => {
    getPinnedNotes.mockResolvedValue([{ path: 'notes/rust.md', title: 'Rust', dailyDate: null }])
    const { view } = await renderSidebar()
    const rust = view.getByRole('button', { name: 'Rust' })

    await rust.click({ button: 'right' })

    await vi.waitFor(() =>
      expect(openNativeContextMenu).toHaveBeenCalledWith({
        items: [
          expect.objectContaining({
            text: 'Unpin Note',
          }),
        ],
      }),
    )
    await expectLocatorToHaveCount(view.getByRole('button', { name: 'Rust' }), 0)
    expect(unpinNote).toHaveBeenCalledWith('notes/rust.md', 1)
  })

  it('restores an optimistically removed pinned row when unpin fails', async () => {
    unpinNote.mockRejectedValueOnce(new Error('disk failed'))
    getPinnedNotes.mockResolvedValue([{ path: 'notes/rust.md', title: 'Rust', dailyDate: null }])
    const { view } = await renderSidebar()
    const rust = view.getByRole('button', { name: 'Rust' })

    await rust.click({ button: 'right' })

    await vi.waitFor(() => expect(unpinNote).toHaveBeenCalledWith('notes/rust.md', 1))
    await expect.element(view.getByRole('button', { name: 'Rust' })).toBeInTheDocument()
  })

  it('the graph footer switches to another recent graph', async () => {
    const { view } = await renderSidebar()

    await view.getByRole('button', { name: /Notes/ }).click()
    const work = page.getByRole('menuitem', { name: 'Work' })
    await expect.element(work).toBeVisible()
    expect(
      [...work.element().querySelectorAll('kbd')].map((keycap) => keycap.textContent),
    ).toContain('2')
    await work.hover()
    await expect.element(page.getByText('iCloud Drive › Kore › Work')).toBeVisible()
    await work.click()
    expect(openRecent).toHaveBeenCalledWith(
      '/Users/mario/Library/Mobile Documents/iCloud~app~kore/Documents/Work',
    )

    await view.getByRole('button', { name: /Notes/ }).click()
    await page.getByRole('menuitem', { name: /open another vault/i }).click()
    expect(chooseGraph).toHaveBeenCalled()
    expect(pickAndOpen).not.toHaveBeenCalled()
  })

  it('the graph footer opens Insights from the graph menu', async () => {
    const { view, navigate } = await renderSidebar()

    await view.getByRole('button', { name: /Notes/ }).click()
    await page.getByRole('menuitem', { name: /insights/i }).click()

    await vi.waitFor(() => expect(navigate).toHaveBeenCalledWith({ kind: 'insights' }))
  })

  it('the graph footer opens user settings from the graph menu', async () => {
    const { view, navigate } = await renderSidebar()

    await view.getByRole('button', { name: /Notes/ }).click()
    await page.getByRole('menuitem', { name: /user settings/i }).click()

    await vi.waitFor(() => expect(navigate).toHaveBeenCalledWith({ kind: 'settings' }))
  })

  it('the graph footer opens the current graph in the system file manager', async () => {
    const { view } = await renderSidebar()

    await view.getByRole('button', { name: /Notes/ }).click()
    await page.getByRole('menuitem', { name: /reveal vault in finder/i }).click()

    expect(revealItemInDir).toHaveBeenCalledWith('/notes')
  })

  it('has one surface: no Home, Chat or Meetings switcher above the nav', async () => {
    const { view } = await renderSidebar()
    await expect.element(view.getByRole('button', { name: /daily notes/i })).toBeVisible()
    expect(view.getByRole('button', { name: 'Home' }).query()).toBeNull()
    expect(view.getByRole('button', { name: 'Meetings' }).query()).toBeNull()
  })

  it('the graph footer recolors the current graph', async () => {
    const { view } = await renderSidebar()

    await view.getByRole('button', { name: /Notes/ }).click()
    await page.getByRole('menuitem', { name: 'Vault color' }).click()
    await page.getByRole('menuitem', { name: 'Teal' }).click()
    await vi.waitFor(() => expect(updateSettingsWith).toHaveBeenCalled())

    // The patch composes over the latest settings at apply time — feed the
    // updater a document and check the record it builds.
    const updater = updateSettingsWith.mock.lastCall?.[0]
    expect(updater?.(DEFAULT_SETTINGS)).toEqual({ graphColors: { '/notes': 'teal' } })
  })
})

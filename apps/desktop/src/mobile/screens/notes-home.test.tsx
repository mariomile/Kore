import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { cleanup, render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { GraphInfo } from '@kore/core'
import { MobileNotesHome } from './notes-home'

/**
 * The Notes tab's home. Its All notes row says how many notes that page
 * lists, the number Settings prints too. The folder tree holds more than
 * that (daily notes are filed in the vault and are not in All notes), so the
 * tree's total is not the row's number.
 */

vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  hasBridge: () => true,
  countNotes: vi.fn(async () => 16),
  getFolderTree: vi.fn(async () => ({
    path: '',
    name: '',
    folders: [],
    notes: [],
    noteCount: 23,
  })),
}))

vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    graph: { root: '/g', name: 'Field Notes', generation: 1 } as GraphInfo,
  }),
}))

const navigate = vi.hoisted(() => vi.fn())
vi.mock('@/routing/router', () => ({
  useRouter: () => ({ navigate }),
}))

const pinnedTypes = vi.hoisted(() => new Set<string>())
vi.mock('@/hooks/use-vault-pins', () => ({
  useVaultPins: () => ({
    places: [],
    isPinned: (pin: { type?: string }) => pin.type !== undefined && pinnedTypes.has(pin.type),
    toggle: vi.fn(),
    move: vi.fn(),
  }),
}))
const types = vi.hoisted(() => ({
  list: [] as {
    key: string
    tag: string
    name: string
    count: number
    children: []
  }[],
}))
vi.mock('@/hooks/use-type-shelves', () => ({
  useTypeShelves: () => ({ types: types.list, tags: [] }),
}))
vi.mock('@/hooks/use-tag-icons', () => ({
  useTagIcons: () => new Map<string, string>(),
}))
vi.mock('@/mobile/pin-picker-drawer', () => ({
  PinPickerDrawer: () => null,
}))

let queryClient: QueryClient

beforeEach(async () => {
  await page.viewport(375, 700)
  queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
})

afterEach(async () => {
  await cleanup()
  queryClient.clear()
  vi.clearAllMocks()
  pinnedTypes.clear()
  types.list = []
})

function mount() {
  return render(
    <QueryClientProvider client={queryClient}>
      <div style={{ height: '100dvh' }}>
        <MobileNotesHome />
      </div>
    </QueryClientProvider>,
  )
}

describe('MobileNotesHome', () => {
  it('counts on the All notes row the notes that page lists, not every file in the vault', async () => {
    await mount()

    const row = page.getByRole('button', { name: /^All notes/ })
    await expect.element(row).toHaveTextContent('16 notes')
    await expect.element(page.getByText('23 notes')).not.toBeInTheDocument()

    await userEvent.click(row)
    expect(navigate).toHaveBeenCalledWith({
      kind: 'allNotes',
      filter: { kind: 'all' },
    })
  })

  it('lists every type not pinned, so a type made on another device shows without pinning', async () => {
    types.list = [
      {
        key: 'company',
        tag: 'Company',
        name: 'Company',
        count: 12,
        children: [],
      },
      { key: 'person', tag: 'person', name: 'person', count: 40, children: [] },
    ]
    pinnedTypes.add('person')
    await mount()

    const list = page.getByRole('list', { name: 'Types' })
    const company = list.getByRole('button', { name: /^Company/ })
    await expect.element(company).toHaveTextContent('12 notes')
    await expect.element(list.getByRole('button', { name: /^Person/ })).not.toBeInTheDocument()

    await userEvent.click(company)
    expect(navigate).toHaveBeenCalledWith({
      kind: 'allNotes',
      filter: { kind: 'tag', tag: 'Company' },
    })
  })

  it('hides the Types section when every type is pinned', async () => {
    types.list = [{ key: 'person', tag: 'person', name: 'person', count: 40, children: [] }]
    pinnedTypes.add('person')
    await mount()

    await expect.element(page.getByRole('button', { name: /^All notes/ })).toBeInTheDocument()
    await expect.element(page.getByRole('heading', { name: 'Types' })).not.toBeInTheDocument()
  })
})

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
  getFolderTree: vi.fn(async () => ({ path: '', name: '', folders: [], notes: [], noteCount: 23 })),
}))

vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'Field Notes', generation: 1 } as GraphInfo }),
}))

const navigate = vi.hoisted(() => vi.fn())
vi.mock('@/routing/router', () => ({
  useRouter: () => ({ navigate }),
}))

vi.mock('@/hooks/use-vault-pins', () => ({
  useVaultPins: () => ({ places: [], isPinned: () => false, toggle: vi.fn(), move: vi.fn() }),
}))
vi.mock('@/mobile/pin-picker-drawer', () => ({
  PinPickerDrawer: () => null,
}))

let queryClient: QueryClient

beforeEach(async () => {
  await page.viewport(375, 700)
  queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } })
})

afterEach(async () => {
  await cleanup()
  queryClient.clear()
  vi.clearAllMocks()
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
    expect(navigate).toHaveBeenCalledWith({ kind: 'allNotes', filter: { kind: 'all' } })
  })
})

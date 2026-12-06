import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { renderHook } from 'vitest-browser-react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { ReactNode } from 'react'
import type { EmbedStatus, FilteredSearchHit, ParsedSearchQuery } from '@kore/core'
import { emptySearchFilters } from '@kore/core'
import { useNoteSearchFeed } from './note-search-feed'

const core = vi.hoisted(() => ({
  searchWithFilters: vi.fn(),
  hybridFilteredSearch: vi.fn(),
}))
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  searchWithFilters: core.searchWithFilters,
  hybridFilteredSearch: core.hybridFilteredSearch,
}))
vi.mock('@/hooks/use-bridge-ready', () => ({ useBridgeReady: () => true }))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'g', generation: 1 } }),
}))
const state = vi.hoisted((): { enabled: boolean; embed: EmbedStatus } => ({
  enabled: true,
  embed: { status: 'ready', model: 'm' },
}))
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({ settings: { semanticSearchEnabled: state.enabled } }),
}))
vi.mock('@/lib/use-embed-status', () => ({
  useEmbedStatus: (active: boolean) => (active ? state.embed : { status: 'uninitialized' }),
}))
const semantic = vi.hoisted(() => ({ ensureEmbeddingsVisibly: vi.fn(async () => {}) }))
vi.mock('@/lib/semantic', () => semantic)

function row(path: string): FilteredSearchHit {
  return {
    path,
    title: path,
    highlightedTitle: path,
    dailyDate: null,
    snippet: null,
    preview: '',
    mtime: 0,
    isPinned: false,
  }
}

function query(text: string, filtered = false): ParsedSearchQuery {
  return { text, filters: emptySearchFilters(), filtered }
}

async function feedFor(search: ParsedSearchQuery) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  const wrapper = ({ children }: { children: ReactNode }) => (
    <QueryClientProvider client={client}>{children}</QueryClientProvider>
  )
  const { result } = await renderHook(() => useNoteSearchFeed(search), { wrapper })
  await vi.waitFor(() => expect(result.current.feed).toBeDefined())
  return result.current.feed!
}

beforeEach(() => {
  state.enabled = true
  state.embed = { status: 'ready', model: 'm' }
  core.searchWithFilters.mockReset().mockResolvedValue([row('notes/lexical.md')])
  core.hybridFilteredSearch.mockReset().mockResolvedValue([row('notes/hybrid.md')])
  semantic.ensureEmbeddingsVisibly.mockClear()
})

describe('useNoteSearchFeed', () => {
  it('blends semantic hits into plain free text once the model is loaded', async () => {
    const feed = await feedFor(query('come curare le piante'))
    expect(feed.hits.map((hit) => hit.path)).toEqual(['notes/hybrid.md'])
    expect(core.hybridFilteredSearch).toHaveBeenCalledWith('come curare le piante', 50)
    expect(core.searchWithFilters).not.toHaveBeenCalled()
  })

  it('stays lexical for filter tokens, the empty list, and with semantic search off', async () => {
    await feedFor(query('plants', true))
    await feedFor(query(''))
    state.enabled = false
    await feedFor(query('plants'))
    expect(core.hybridFilteredSearch).not.toHaveBeenCalled()
    expect(core.searchWithFilters).toHaveBeenCalledTimes(3)
  })

  it('searches lexically while a released model reloads', async () => {
    state.embed = { status: 'unloaded', model: 'm' }
    const feed = await feedFor(query('plants'))
    expect(feed.hits.map((hit) => hit.path)).toEqual(['notes/lexical.md'])
    expect(semantic.ensureEmbeddingsVisibly).toHaveBeenCalledTimes(1)
  })
})

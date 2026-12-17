import { useSyncExternalStore, type ReactNode } from 'react'
import { renderHook } from 'vitest-browser-react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  findSplitTab,
  paneLeaves,
  type OpenPageTab,
  type OpenSplitTab,
  type WorkspaceTabs,
} from '@kore/core'
import type { NoteFindActions } from '@/providers/note-find-provider'
import type { Route } from '@/routing/route'
import { MAIN_PANE_ID, PanesProvider, usePanes, type PanesValue } from './panes-provider'

const GRAPH_ROOT = '/graph'

/**
 * The workspace layout is a tiny external store standing in for the real
 * provider: the pane model only reads one graph's tabs and rewrites them, so
 * the test drives exactly that surface and reads back what was written.
 */
const layoutStore = vi.hoisted(() => {
  const empty = { tabs: [], activeKey: null }
  let tabs: Record<string, unknown> = {}
  const listeners = new Set<() => void>()
  /** Mutations held back while the stored layout is "still loading". */
  let held: (() => void)[] | null = null
  return {
    empty,
    hold(): void {
      held = []
    },
    release(): void {
      const replay = held ?? []
      held = null
      for (const run of replay) {
        run()
      }
    },
    queue(run: () => void): void {
      if (held === null) {
        run()
      } else {
        held.push(run)
      }
    },
    get: (root: string): unknown => tabs[root] ?? empty,
    subscribe(listener: () => void): () => void {
      listeners.add(listener)
      return () => {
        listeners.delete(listener)
      }
    },
    set(root: string, value: unknown): void {
      tabs = { ...tabs, [root]: value }
      for (const listener of listeners) {
        listener()
      }
    },
    reset(): void {
      tabs = {}
      held = null
    },
  }
})

vi.mock('@/providers/workspace-layout-provider', () => ({
  useWorkspaceLayout: (root: string | null) =>
    useSyncExternalStore(layoutStore.subscribe, () =>
      root === null ? layoutStore.empty : layoutStore.get(root),
    ),
  useUpdateWorkspaceLayout:
    () => (root: string, mutate: (current: WorkspaceTabs) => WorkspaceTabs) => {
      layoutStore.queue(() => {
        const current = layoutStore.get(root) as WorkspaceTabs
        const next = mutate(current)
        if (next !== current) {
          layoutStore.set(root, next)
        }
      })
    },
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: GRAPH_ROOT } }),
}))

const a: OpenPageTab = { kind: 'note', path: 'notes/a.md', pinned: false }
const b: OpenPageTab = { kind: 'note', path: 'notes/b.md', pinned: false }
const routeA: Route = { kind: 'note', path: 'notes/a.md' }
const routeB: Route = { kind: 'note', path: 'notes/b.md' }
const routeC: Route = { kind: 'note', path: 'notes/c.md' }

function stored(): WorkspaceTabs {
  return layoutStore.get(GRAPH_ROOT) as WorkspaceTabs
}

/** The window on one page tab, as the tab model would have left it. */
function seedOnPage(...tabs: OpenPageTab[]): void {
  layoutStore.set(GRAPH_ROOT, { tabs, activeKey: `note:${(tabs[0] as { path: string }).path}` })
}

function wrapperOn(route: Route) {
  return function Wrapper({ children }: { children: ReactNode }) {
    return <PanesProvider initialRoute={route}>{children}</PanesProvider>
  }
}

function routeOf(panes: PanesValue, paneId: string): Route {
  return panes.paneHandle(paneId).router.getSnapshot().route
}

function splitOnScreen(panes: PanesValue): OpenSplitTab {
  const { split } = panes
  if (split === null) {
    throw new Error('no split on screen')
  }
  return split
}

function stubFindActions(): NoteFindActions {
  return { openForPath: () => true, next: () => {}, previous: () => {}, close: () => {} }
}

/** Open `b` to the right of the main pane's `a`: the usual first split. */
async function splitAB() {
  seedOnPage(a)
  const hook = await renderHook(usePanes, { wrapper: wrapperOn(routeA) })
  await hook.act(() => {
    hook.result.current.openInPane(routeB, { from: MAIN_PANE_ID })
  })
  return hook
}

afterEach(() => {
  layoutStore.reset()
})

describe('PanesProvider', () => {
  it('starts on one page, with no split on screen', async () => {
    seedOnPage(a)
    const { result } = await renderHook(usePanes, { wrapper: wrapperOn(routeA) })
    expect(result.current.split).toBeNull()
    expect(result.current.activePane.id).toBe(MAIN_PANE_ID)
    expect(result.current.main.router.getSnapshot().route).toEqual(routeA)
  })

  it('turns the page and the opened one into a split tab', async () => {
    const { result } = await splitAB()
    const split = splitOnScreen(result.current)
    expect(stored().tabs).toEqual([split])
    expect(stored().activeKey).toBe(`split:${split.id}`)
    expect(result.current.main.router.getSnapshot().route).toEqual({ kind: 'split', id: split.id })

    const [left, right] = paneLeaves(split.tree)
    expect(left!.page).toEqual(a)
    expect(right!.page).toEqual(b)
    expect(routeOf(result.current, left!.id)).toEqual(routeA)
    expect(routeOf(result.current, right!.id)).toEqual(routeB)
    expect(result.current.activePane.id).toBe(right!.id)
  })

  it('opens an empty pane on the launcher', async () => {
    seedOnPage(a)
    const { result, act } = await renderHook(usePanes, { wrapper: wrapperOn(routeA) })
    await act(() => {
      result.current.splitPane(MAIN_PANE_ID, 'bottom')
    })
    const split = splitOnScreen(result.current)
    expect(split.tree.kind === 'split' && split.tree.axis).toBe('column')
    const [, fresh] = paneLeaves(split.tree)
    expect(fresh!.page).toBeNull()
    expect(routeOf(result.current, fresh!.id)).toEqual({ kind: 'launcher' })
  })

  it('reuses the pane already on that side', async () => {
    const { result, act } = await splitAB()
    const [left, right] = paneLeaves(splitOnScreen(result.current).tree)
    await act(() => {
      result.current.openInPane(routeC, { from: left!.id })
    })
    expect(paneLeaves(splitOnScreen(result.current).tree)).toHaveLength(2)
    expect(routeOf(result.current, right!.id)).toEqual(routeC)
  })

  it('keeps a page in one place: arriving at it focuses the pane that shows it', async () => {
    const { result, act } = await splitAB()
    const [left, right] = paneLeaves(splitOnScreen(result.current).tree)
    await act(() => {
      result.current.setActivePane(left!.id)
    })
    await act(() => {
      result.current.paneHandle(left!.id).router.navigate(routeB)
    })
    expect(routeOf(result.current, left!.id)).toEqual(routeA)
    expect(result.current.activePane.id).toBe(right!.id)
  })

  it('records what a pane arrives at, absorbing that page’s own tab', async () => {
    const { result, act } = await splitAB()
    const [, right] = paneLeaves(splitOnScreen(result.current).tree)
    layoutStore.set(GRAPH_ROOT, { ...stored(), tabs: [...stored().tabs, { ...a, path: 'c' }] })
    const c: OpenPageTab = { kind: 'note', path: 'c', pinned: false }
    await act(() => {
      result.current.recordPanePage(right!.id, { kind: 'note', path: 'c' }, c)
    })
    const split = splitOnScreen(result.current)
    expect(paneLeaves(split.tree)[1]!.page).toEqual(c)
    expect(stored().tabs).toEqual([split])
  })

  it('drops a page on an edge as a new pane, and on the centre into that pane', async () => {
    const { result, act } = await splitAB()
    const split = splitOnScreen(result.current)
    const [left] = paneLeaves(split.tree)
    const c: OpenPageTab = { kind: 'note', path: 'notes/c.md', pinned: false }
    await act(() => {
      result.current.dropPage(c, { nodeId: split.tree.id, zone: 'bottom' })
    })
    expect(paneLeaves(splitOnScreen(result.current).tree).map((leaf) => leaf.page)).toEqual([
      a,
      b,
      c,
    ])

    const d: OpenPageTab = { kind: 'note', path: 'notes/d.md', pinned: false }
    await act(() => {
      result.current.dropPage(d, { nodeId: left!.id, zone: 'center' })
    })
    expect(routeOf(result.current, left!.id)).toEqual({ kind: 'note', path: 'notes/d.md' })
  })

  it('drops the page on screen on an edge as an empty pane beside it', async () => {
    seedOnPage(a)
    const { result, act } = await renderHook(usePanes, { wrapper: wrapperOn(routeA) })
    await act(() => {
      result.current.dropPage(a, { nodeId: MAIN_PANE_ID, zone: 'right' })
    })
    const [kept, fresh] = paneLeaves(splitOnScreen(result.current).tree)
    expect(kept!.page).toEqual(a)
    expect(fresh!.page).toBeNull()
  })

  it('arrives in the pane showing a dropped page with the dropped payload', async () => {
    const day: OpenPageTab = {
      kind: 'surface',
      surface: 'daily',
      date: '2026-12-01',
      pinned: false,
    }
    const { result, act } = await splitAB()
    const [left] = paneLeaves(splitOnScreen(result.current).tree)
    await act(() => {
      result.current.paneHandle(left!.id).router.navigate({ kind: 'daily', date: '2026-12-01' })
    })
    await act(() => {
      result.current.recordPanePage(left!.id, { kind: 'daily', date: '2026-12-01' }, day)
    })
    await act(() => {
      result.current.dropPage(
        { ...day, date: '2026-12-05' },
        { nodeId: MAIN_PANE_ID, zone: 'right' },
      )
    })
    expect(routeOf(result.current, left!.id)).toEqual({ kind: 'daily', date: '2026-12-05' })
  })

  it('sends a chat route to the pane that already shows the chat', async () => {
    const chat: OpenPageTab = { kind: 'chat', conversationId: 'c1', pinned: false }
    const { result, act } = await splitAB()
    const [left, right] = paneLeaves(splitOnScreen(result.current).tree)
    await act(() => {
      result.current.recordPanePage(right!.id, { kind: 'chat' }, chat)
    })
    await act(() => {
      result.current.setActivePane(left!.id)
    })
    await act(() => {
      result.current.paneHandle(left!.id).router.navigate({ kind: 'chat' })
    })
    expect(routeOf(result.current, left!.id)).toEqual(routeA)
    expect(result.current.activePane.id).toBe(right!.id)
  })

  it('shows a split asked for while the stored layout is still loading', async () => {
    seedOnPage(a)
    const { result, act } = await renderHook(usePanes, { wrapper: wrapperOn(routeA) })
    layoutStore.hold()
    await act(() => {
      result.current.splitPane(MAIN_PANE_ID, 'right')
    })
    expect(result.current.split).toBeNull()
    await act(async () => {
      layoutStore.release()
      await Promise.resolve()
    })
    expect(paneLeaves(splitOnScreen(result.current).tree)).toHaveLength(2)
  })

  it('settles back into one page tab when the second-last pane closes', async () => {
    const { result, act } = await splitAB()
    const [, right] = paneLeaves(splitOnScreen(result.current).tree)
    await act(() => {
      result.current.closePane(right!.id)
    })
    expect(result.current.split).toBeNull()
    expect(stored().tabs).toEqual([a])
    expect(result.current.main.router.getSnapshot().route).toEqual(routeA)
  })

  it('moves a pane to its own tab, which becomes the active one', async () => {
    const { result, act } = await splitAB()
    const [left] = paneLeaves(splitOnScreen(result.current).tree)
    await act(() => {
      result.current.movePaneToTab(left!.id)
    })
    expect(result.current.split).toBeNull()
    expect(stored().tabs).toEqual([b, a])
    expect(stored().activeKey).toBe('note:notes/a.md')
    expect(result.current.main.router.getSnapshot().route).toEqual(routeA)
  })

  it('zooms a pane and back, and moves the focus by direction', async () => {
    const { result, act } = await splitAB()
    const [left, right] = paneLeaves(splitOnScreen(result.current).tree)
    await act(() => {
      result.current.toggleZoom(left!.id)
    })
    expect(result.current.zoomed).toBe(left!.id)
    expect(result.current.activePane.id).toBe(left!.id)
    await act(() => {
      result.current.toggleZoom(left!.id)
    })
    expect(result.current.zoomed).toBeNull()

    await act(() => {
      result.current.focusPane('right')
    })
    expect(result.current.activePane.id).toBe(right!.id)
    await act(() => {
      result.current.focusPane('right')
    })
    expect(result.current.activePane.id).toBe(right!.id)
  })

  it('swaps a pane with its partner and resizes a split', async () => {
    const { result, act } = await splitAB()
    const split = splitOnScreen(result.current)
    const [left] = paneLeaves(split.tree)
    await act(() => {
      result.current.swapPane(left!.id)
    })
    expect(paneLeaves(splitOnScreen(result.current).tree).map((leaf) => leaf.page)).toEqual([b, a])

    await act(() => {
      result.current.resizeSplit(split.tree.id, [0.3, 0.7])
    })
    const tree = splitOnScreen(result.current).tree
    expect(tree.kind === 'split' && tree.sizes).toEqual([0.3, 0.7])
    await act(() => {
      result.current.equalizeSplit()
    })
    const equal = splitOnScreen(result.current).tree
    expect(equal.kind === 'split' && equal.sizes).toEqual([0.5, 0.5])
  })

  it('leaves the split when its tab is closed from another surface', async () => {
    const { result, act } = await splitAB()
    const split = splitOnScreen(result.current)
    await act(() => {
      layoutStore.set(GRAPH_ROOT, { tabs: [a], activeKey: 'note:notes/a.md' })
    })
    expect(findSplitTab(stored(), split.id)).toBeNull()
    await expect.poll(() => result.current.main.router.getSnapshot().route).toEqual(routeA)
  })

  it('hands window Find to the active pane', async () => {
    const { result, act } = await splitAB()
    const [left, right] = paneLeaves(splitOnScreen(result.current).tree)
    const leftActions = stubFindActions()
    const rightActions = stubFindActions()
    await act(() => {
      result.current.registerFindActions(left!.id, leftActions)
      result.current.registerFindActions(right!.id, rightActions)
    })
    expect(result.current.activeFindActions()).toBe(rightActions)
    await act(() => {
      result.current.setActivePane(left!.id)
    })
    expect(result.current.activeFindActions()).toBe(leftActions)
  })
})

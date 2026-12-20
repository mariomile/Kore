import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import {
  DndContext,
  PointerSensor,
  useSensor,
  useSensors,
  type Activators,
  type DragEndEvent,
  type SensorInstance,
  type SensorOptions,
  type SensorProps,
} from '@dnd-kit/core'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import {
  useCallback,
  useState,
  useSyncExternalStore,
  type ReactElement,
  type ReactNode,
} from 'react'
import {
  paneLeaves,
  setBridge,
  type OpenPageTab,
  type OpenSplitTab,
  type WorkspaceTabs,
} from '@kore/core'
import type { CommandContext } from '@/lib/commands/types'
import type { Route } from '@/routing/route'
import { dropTab, resolveTabDrop, zoneDropId } from '@/lib/tab-drop'
import { tabDropCollision } from '@/lib/tab-drop-collision'
import { MAIN_PANE_ID, PanesProvider, usePanes } from '@/providers/panes-provider'
import { SidebarProvider } from '@/providers/sidebar-provider'
import { PaneDragContext } from './pane-drop-zones'
import { WorkspacePane } from './workspace-pane'

/**
 * The workspace's content column with a split tab on screen: its panes, the
 * gaps between them, and the drags that build splits. The routed content and
 * the Find bar are stubbed: the panes' own wiring (their routers, tab and
 * Find stores) is what this covers, not what a route renders inside them.
 */

const GRAPH_ROOT = '/g'

const settingsStore = vi.hoisted(() => {
  interface Doc {
    openTabs: Record<string, WorkspaceTabs>
  }
  let doc: Doc = { openTabs: {} }
  const listeners = new Set<() => void>()
  return {
    get: (): Doc => doc,
    subscribe(listener: () => void): () => void {
      listeners.add(listener)
      return () => {
        listeners.delete(listener)
      }
    },
    update(updater: (current: Doc) => Partial<Doc>): void {
      doc = { ...doc, ...updater(doc) }
      for (const listener of listeners) listener()
    },
    seed(tabs: WorkspaceTabs): void {
      doc = { openTabs: { [GRAPH_ROOT]: tabs } }
      for (const listener of listeners) listener()
    },
  }
})

vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: useSyncExternalStore(settingsStore.subscribe, settingsStore.get),
    updateSettings: () => {},
    updateSettingsWith: settingsStore.update,
  }),
}))
vi.mock('@/providers/workspace-layout-provider', async () => {
  const { useSyncExternalStore } = await import('react')
  const none: WorkspaceTabs = { tabs: [], activeKey: null }
  const tabsOf = (root: string | null): WorkspaceTabs =>
    root === null ? none : (settingsStore.get().openTabs[root] ?? none)
  const updateLayout = (root: string, mutate: (current: WorkspaceTabs) => WorkspaceTabs) => {
    const current = tabsOf(root)
    const next = mutate(current)
    if (next !== current) {
      settingsStore.update((doc) => ({ openTabs: { ...doc.openTabs, [root]: next } }))
    }
  }
  return {
    useWorkspaceLayout: (root: string | null) =>
      useSyncExternalStore(settingsStore.subscribe, () => tabsOf(root)),
    useUpdateWorkspaceLayout: () => updateLayout,
  }
})
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: GRAPH_ROOT, name: 'g', generation: 1 }, indexing: false }),
}))
vi.mock('@/providers/chat-provider', () => ({ useOptionalChatSession: () => null }))
/**
 * The routed view, reduced to the one behaviour that matters here: a note
 * route focuses its editor when the pane arrives on it. The stand-in latches
 * the same rule `SingleNoteView` does, namely that an arrival takes the caret
 * only when its pane is the active one, so a pane that focuses out of turn
 * shows up as the wrong pane ending active, exactly as it does in the app.
 */
vi.mock('@/components/route-content', async () => {
  const { useEffect, useRef, useState } = await import('react')
  const { usePaneIsActive } = await import('@/providers/panes-provider')
  const { useRouter } = await import('@/routing/router')
  function RouteContent(): ReactElement {
    const editor = useRef<HTMLInputElement>(null)
    const { arrivalSeq } = useRouter()
    const paneIsActive = usePaneIsActive()
    const [arrival, setArrival] = useState({ seq: arrivalSeq, focus: paneIsActive })
    if (arrival.seq !== arrivalSeq) {
      setArrival({ seq: arrivalSeq, focus: paneIsActive })
    }
    useEffect(() => {
      if (arrival.focus) {
        editor.current?.focus()
      }
    }, [arrival])
    return <input ref={editor} data-testid="route-content" readOnly value="Route content" />
  }
  return { RouteContent }
})
vi.mock('@/components/note-find-bar', () => ({ NoteFindBar: () => null }))

setBridge({
  invoke: async () => [],
  listen: async () => () => {},
})

/** Every capability a command could ask for; the strip's "+" menu never runs one here. */
function stubCommandContext(): CommandContext {
  return {
    navigate: () => {},
    route: () => ({ kind: 'today' }),
    notePath: () => null,
    back: () => {},
    forward: () => {},
    undo: () => {},
    redo: () => {},
    clearScrollState: () => {},
    toggleTheme: () => {},
    toggleSidebar: () => {},
    toggleContextSidebar: () => {},
    toggleFocusMode: () => {},
    newChat: () => 'chat-new',
    openNoteFind: () => {},
    findNextInNote: () => {},
    findPreviousInNote: () => {},
    switchGraph: () => {},
    toggleAudioMemo: () => {},
    generation: () => null,
    graphRoot: () => GRAPH_ROOT,
    openPalette: () => {},
    openShortcuts: () => {},
    openVaultReplace: () => {},
    openTemplatePicker: () => {},
    openTemplateCreate: () => {},
    enableSemanticSearch: () => {},
    summarizeNote: () => {},
    nextTab: () => {},
    previousTab: () => {},
    closeActiveTab: () => {},
    closePane: () => {},
    focusPane: () => {},
    splitPane: () => {},
    zoomPane: () => {},
  }
}

const COMMAND_CONTEXT = stubCommandContext()

function firePointer(element: Element, type: string, init: PointerEventInit): void {
  element.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, ...init }))
}

/**
 * The frame's drag context, as the strip sees it: the 4px activation distance
 * is what keeps a plain click on a pill a click.
 */
function DragHarness({ children }: { children: ReactNode }): ReactElement {
  const sensors = useSensors(useSensor(PointerSensor, { activationConstraint: { distance: 4 } }))
  return <DndContext sensors={sensors}>{children}</DndContext>
}

/** Viewport coordinates, the shape dnd-kit's sensors speak in. */
interface Point {
  x: number
  y: number
}

interface DragControl {
  move(coordinates: Point): void
  end(): void
}

/**
 * The drag the test drives. dnd-kit's own PointerSensor ignores synthetic
 * `pointermove` events in this harness, so the drag is steered through a
 * sensor of our own: it starts on `pointerdown` where the pointer is and
 * hands the test the two calls dnd-kit would otherwise make from real
 * pointer events. Everything downstream (measuring, collision, `onDragEnd`,
 * the strip's monitor) is the real thing.
 */
let dragControl: DragControl | null = null
/** What dnd-kit currently reports the drag is over, as ids, live. */
let dragOverId: string | null = null

class TestDragSensor implements SensorInstance {
  autoScrollEnabled = false

  static activators: Activators<SensorOptions> = [
    { eventName: 'onPointerDown', handler: () => true },
  ]

  constructor(props: SensorProps<SensorOptions>) {
    const { event } = props
    dragControl = {
      move: (coordinates) => {
        props.onMove(coordinates)
      },
      end: () => {
        props.onEnd()
      },
    }
    props.onStart(
      event instanceof PointerEvent ? { x: event.clientX, y: event.clientY } : { x: 0, y: 0 },
    )
  }
}

/** The frame's drag wiring: the same collision, resolver and pane call. */
function DragFrame({ children }: { children: ReactNode }): ReactElement {
  const panes = usePanes()
  const [dragging, setDragging] = useState(false)
  const sensors = useSensors(useSensor(TestDragSensor))
  const handleDragEnd = useCallback(
    (event: DragEndEvent): void => {
      setDragging(false)
      dropTab(
        resolveTabDrop(event.active, event.over),
        { activeConversationId: null, openConversation: undefined },
        panes,
      )
    },
    [panes],
  )
  return (
    <DndContext
      sensors={sensors}
      collisionDetection={tabDropCollision}
      onDragStart={() => {
        setDragging(true)
      }}
      onDragOver={(event) => {
        dragOverId = event.over === null ? null : String(event.over.id)
      }}
      onDragCancel={() => {
        setDragging(false)
      }}
      onDragEnd={handleDragEnd}
    >
      <PaneDragContext value={{ dragging }}>{children}</PaneDragContext>
    </DndContext>
  )
}

/** Press the pill, then let the caller steer the drag from its centre. */
function startDrag(pill: Element): DragControl {
  dragOverId = null
  const rect = pill.getBoundingClientRect()
  firePointer(pill, 'pointerdown', {
    pointerId: 3,
    isPrimary: true,
    button: 0,
    clientX: rect.left + rect.width / 2,
    clientY: rect.top + rect.height / 2,
  })
  if (dragControl === null) {
    throw new Error('the drag never started')
  }
  return dragControl
}

/**
 * Move the pointer to the middle of `target` and wait until dnd-kit agrees
 * the drag is over `expected`: `over` is settled a render after the move, and
 * dropping before then would end the drag over nothing.
 */
async function dragOver(drag: DragControl, target: Element, expected: string): Promise<void> {
  const rect = target.getBoundingClientRect()
  drag.move({ x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 })
  await vi.waitFor(() => {
    expect(dragOverId).toBe(expected)
  })
}

/** A control outside every pane, so pressing it activates no pane by itself. */
function SplitDownButton(): ReactElement {
  const { splitPane, activePane } = usePanes()
  return (
    <button
      type="button"
      onClick={() => {
        splitPane(activePane.id, 'bottom')
      }}
    >
      Split down
    </button>
  )
}

type Harness = 'plain' | 'drag' | 'dragging'

/** The content column as the window mounts it, on `initialRoute`. */
function renderColumn(harness: Harness, initialRoute: Route = SPLIT_ROUTE) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  const column = (
    <>
      <SplitDownButton />
      <div className="flex h-[560px] w-[900px]">
        <WorkspacePane commandContext={COMMAND_CONTEXT} showSidebarToggle showContextToggle />
      </div>
    </>
  )
  return render(
    <QueryClientProvider client={client}>
      <SidebarProvider>
        <PanesProvider initialRoute={initialRoute}>
          {harness === 'drag' ? (
            <DragFrame>{column}</DragFrame>
          ) : (
            // Every strip monitors the frame's drag context, and the drop
            // zones register in it.
            <DragHarness>
              <PaneDragContext value={{ dragging: harness === 'dragging' }}>
                {column}
              </PaneDragContext>
            </DragHarness>
          )}
        </PanesProvider>
      </SidebarProvider>
    </QueryClientProvider>,
  )
}

afterEach(() => {
  settingsStore.seed({ tabs: [], activeKey: null })
})

const DAILY: OpenPageTab = { kind: 'surface', surface: 'daily', date: null, pinned: false }
const TASKS: OpenPageTab = { kind: 'surface', surface: 'tasks', pinned: false }

/** Daily beside Tasks, as one split tab. */
const SPLIT: OpenSplitTab = {
  kind: 'split',
  id: 'split-1',
  tree: {
    kind: 'split',
    id: 'node-1',
    axis: 'row',
    sizes: [0.5, 0.5],
    children: [
      { kind: 'pane', id: 'pane-1', page: DAILY },
      { kind: 'pane', id: 'pane-2', page: TASKS },
    ],
  },
  activePane: 'pane-1',
  pinned: false,
}
const SPLIT_ROUTE = { kind: 'split', id: SPLIT.id } as const
const SPLIT_TABS: WorkspaceTabs = { tabs: [SPLIT], activeKey: 'split:split-1' }

/**
 * Two page tabs, no split: what a drag builds one from. Both are surfaces,
 * because a note tab whose file the index cannot resolve is pruned from the
 * strip (`useOpenTabItems`), and this suite's bridge resolves none.
 */
const TWO_PAGE_TABS: WorkspaceTabs = { tabs: [DAILY, TASKS], activeKey: 'surface:daily' }

function storedSplit(): OpenSplitTab | undefined {
  return (settingsStore.get().openTabs[GRAPH_ROOT]?.tabs ?? []).find(
    (tab): tab is OpenSplitTab => tab.kind === 'split',
  )
}

function storedSizes(): readonly number[] | undefined {
  const tree = storedSplit()?.tree
  return tree?.kind === 'split' ? tree.sizes : undefined
}

describe('WorkspacePane with a split tab', () => {
  it('shows each pane of the split, and a click makes one the active pane', async () => {
    settingsStore.seed(SPLIT_TABS)
    const view = await renderColumn('plain')
    const panes = view.getByTestId('split-pane').all()
    expect(panes).toHaveLength(2)

    await expect.element(panes[0]!).toHaveAttribute('data-active', 'true')
    expect(panes[1]!.element().getAttribute('data-active')).toBeNull()

    await userEvent.click(panes[1]!)
    await expect.element(panes[1]!).toHaveAttribute('data-active', 'true')
    expect(panes[0]!.element().getAttribute('data-active')).toBeNull()
    expect(storedSplit()?.activePane).toBe('pane-2')

    await view.unmount()
  })

  it('drags the gap between panes, commits on release, and a cancel stops following', async () => {
    settingsStore.seed(SPLIT_TABS)
    const view = await renderColumn('plain')
    const gap = view.getByRole('separator', { name: 'Resize panes side by side' }).element()
    // The share a pane takes sits on the box around it.
    const left = view
      .getByTestId('split-pane')
      .all()[0]!
      .element()
      .closest<HTMLElement>('[style*="flex"]')!
    const rect = gap.getBoundingClientRect()
    const x = rect.left + rect.width / 2

    firePointer(gap, 'pointerdown', { pointerId: 1, isPrimary: true, button: 0, clientX: x })
    firePointer(gap, 'pointermove', { pointerId: 1, clientX: x + 120 })
    await vi.waitFor(() => {
      expect(Number(left.style.flexGrow)).toBeGreaterThan(0.5)
    })
    // Live only while dragging: nothing is written until the drag ends.
    expect(storedSizes()).toEqual([0.5, 0.5])

    // The OS claims the gesture: the shares reached so far stick, and the
    // gap stops following the pointer.
    firePointer(gap, 'pointercancel', { pointerId: 1 })
    await vi.waitFor(() => {
      expect(storedSizes()?.[0]).toBeGreaterThan(0.5)
    })
    const settled = left.style.flexGrow
    firePointer(gap, 'pointermove', { pointerId: 1, clientX: x + 300 })
    await new Promise((resolve) => requestAnimationFrame(resolve))
    expect(left.style.flexGrow).toBe(settled)

    await view.unmount()
  })

  it('a double-click on the gap gives every pane an equal share', async () => {
    settingsStore.seed({
      ...SPLIT_TABS,
      tabs: [{ ...SPLIT, tree: { ...SPLIT.tree, sizes: [0.3, 0.7] } as OpenSplitTab['tree'] }],
    })
    const view = await renderColumn('plain')
    await userEvent.dblClick(view.getByRole('separator', { name: 'Resize panes side by side' }))
    await vi.waitFor(() => {
      expect(storedSizes()).toEqual([0.5, 0.5])
    })
    await view.unmount()
  })

  it('splitting the active pane down leaves the new pane active and focused', async () => {
    settingsStore.seed(SPLIT_TABS)
    const view = await renderColumn('plain')
    // Outside every pane, so pressing it changes no pane's activation itself.
    await userEvent.click(view.getByRole('button', { name: 'Split down' }))

    await vi.waitFor(() => {
      expect(view.getByTestId('split-pane').all()).toHaveLength(3)
    })
    const fresh = paneLeaves(storedSplit()!.tree).find((leaf) => leaf.page === null)
    expect(fresh).toBeDefined()
    await vi.waitFor(() => {
      const active = view
        .getByTestId('split-pane')
        .all()
        .find((pane) => pane.element().getAttribute('data-active') === 'true')
      expect(active?.element().contains(document.activeElement)).toBe(true)
      expect(storedSplit()?.activePane).toBe(fresh!.id)
    })

    await view.unmount()
  })

  it('closing a pane of two settles back into its page tab', async () => {
    settingsStore.seed(SPLIT_TABS)
    settingsStore.update(() => ({ sidebarTabs: true }) as never)
    const view = await renderColumn('plain')

    // No strip: each pane keeps its own close in its corner.
    expect(view.container.querySelector('[role="tablist"]')).toBeNull()
    const closes = view.getByRole('button', { name: 'Close pane' }).all()
    expect(closes).toHaveLength(2)

    await closes[1]!.click()
    await vi.waitFor(() => {
      expect(view.getByTestId('split-pane').all()).toHaveLength(0)
    })
    expect(settingsStore.get().openTabs[GRAPH_ROOT]).toEqual({
      tabs: [DAILY],
      activeKey: 'surface:daily',
    })
    // The main pane has nothing to close.
    expect(view.container.querySelector('button[aria-label="Close pane"]')).toBeNull()

    await view.unmount()
  })

  it('shows drop zones over every pane, and the split rim, only while a tab drags', async () => {
    settingsStore.seed(SPLIT_TABS)
    const idle = await renderColumn('plain')
    expect(idle.getByTestId('pane-drop-zones').all()).toHaveLength(0)
    await idle.unmount()

    const view = await renderColumn('dragging')
    expect(view.getByTestId('pane-drop-zones').all()).toHaveLength(2)
    for (const paneId of ['pane-1', 'pane-2']) {
      for (const zone of ['center', 'left', 'right', 'top', 'bottom'] as const) {
        await expect.element(view.getByTestId(zoneDropId(paneId, zone))).toBeInTheDocument()
      }
    }
    await expect.element(view.getByTestId('split-drop-rim')).toBeInTheDocument()

    await view.unmount()
  })

  it("drops a page tab on the main pane's right edge and the two become a split", async () => {
    settingsStore.seed(TWO_PAGE_TABS)
    const view = await renderColumn('drag', { kind: 'today' })
    const pills = view.getByTestId('workspace-pane').element().querySelectorAll('[role="tab"]')
    expect(pills).toHaveLength(2)

    const drag = startDrag(pills[1]!)
    await vi.waitFor(() => {
      expect(view.getByTestId('pane-drop-zones').all()).toHaveLength(1)
    })
    const zone = view.getByTestId(zoneDropId(MAIN_PANE_ID, 'right')).element()
    await dragOver(drag, zone, zoneDropId(MAIN_PANE_ID, 'right'))
    drag.end()

    await vi.waitFor(() => {
      const split = storedSplit()
      expect(split).toBeDefined()
      expect(paneLeaves(split!.tree).map((leaf) => leaf.page)).toEqual([DAILY, TASKS])
      // The dragged tab went into the split rather than staying beside it.
      expect(settingsStore.get().openTabs[GRAPH_ROOT]?.tabs).toEqual([split])
    })
    await expect.poll(() => view.getByTestId('split-pane').all()).toHaveLength(2)

    await view.unmount()
  })

  it('drops a pill on its own strip and the strip reorders', async () => {
    settingsStore.seed(TWO_PAGE_TABS)
    const view = await renderColumn('drag', { kind: 'today' })
    const pills = view.getByTestId('workspace-pane').element().querySelectorAll('[role="tab"]')
    expect(pills).toHaveLength(2)

    const drag = startDrag(pills[1]!)
    await dragOver(drag, pills[0]!, 'surface:daily')
    drag.end()

    await vi.waitFor(() => {
      const tabs = settingsStore.get().openTabs[GRAPH_ROOT]?.tabs ?? []
      expect(tabs.map((tab) => (tab.kind === 'surface' ? tab.surface : tab.kind))).toEqual([
        'tasks',
        'daily',
      ])
    })

    await view.unmount()
  })
})

import {
  memo,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type PointerEvent as ReactPointerEvent,
  type ReactElement,
  type ReactNode,
} from 'react'
import {
  paneRects,
  type OpenPageTab,
  type OpenSplitTab,
  type PaneSplit,
  type PaneTree,
} from '@kore/core'
import { PaneCard } from '@/components/pane-card'
import { PaneDropZones } from '@/components/pane-drop-zones'
import { cn } from '@/lib/utils'
import { useOptionalChatSession } from '@/providers/chat-provider'
import { FocusedDailyArrivalReset, FocusedDailyProvider } from '@/providers/focused-daily-provider'
import { NoteFindProvider } from '@/providers/note-find-provider'
import { openTabForRoute, routeForOpenTab } from '@/providers/open-tab'
import {
  INERT_OPEN_TABS,
  OpenTabsValueProvider,
  type OpenTabsValue,
} from '@/providers/open-tabs-provider'
import { PaneScope, usePanes } from '@/providers/panes-provider'
import { RouterProvider, useRouter } from '@/routing/router'

/** The smallest share a drag leaves a pane, so none collapses to nothing. */
const MIN_PANE_PX = 240
/** The gap between two panes: the gutter you see, and the handle you drag. */
const GAP_PX = 8

const EPSILON = 1e-6

interface SplitTabViewProps {
  split: OpenSplitTab
  /** The pane zoomed to fill the tab, or null. */
  zoomed: string | null
  /** The context rail sits at this view's right edge. */
  railBeside: boolean
}

/**
 * A split tab on screen: its panes tiled as the tree says, an 8px gap between
 * any two (no divider lines; the gap is the handle: drag it to resize,
 * double-click it to even the panes out). While a page is dragged, the
 * split's outer rim takes it along a whole edge.
 */
export function SplitTabView({ split, zoomed, railBeside }: SplitTabViewProps): ReactElement {
  // The rail opener goes to the pane in the top right corner, where the
  // rail's own toggle would be.
  const railPane = useMemo(() => {
    if (!railBeside) {
      return null
    }
    let best: { id: string; y: number } | null = null
    for (const [id, rect] of paneRects(split.tree)) {
      if (Math.abs(rect.x + rect.width - 1) < EPSILON && (best === null || rect.y < best.y)) {
        best = { id, y: rect.y }
      }
    }
    return best?.id ?? null
  }, [split.tree, railBeside])

  return (
    <div data-testid="split-tab" className="relative flex h-full min-h-0 min-w-0">
      {zoomed === null ? (
        <SplitNode node={split.tree} railPane={railPane} />
      ) : (
        <SplitPane key={zoomed} id={zoomed} nearestRail={railBeside} />
      )}
      {zoomed === null ? <PaneDropZones nodeId={split.tree.id} shape="split" /> : null}
    </div>
  )
}

function SplitNode({
  node,
  railPane,
}: {
  node: PaneTree<OpenPageTab>
  railPane: string | null
}): ReactElement {
  if (node.kind === 'pane') {
    return <SplitPane id={node.id} nearestRail={node.id === railPane} />
  }
  return <SplitRow node={node} railPane={railPane} />
}

/** One split node: its children side by side (row) or stacked (column), gaps between. */
function SplitRow({
  node,
  railPane,
}: {
  node: PaneSplit<OpenPageTab>
  railPane: string | null
}): ReactElement {
  const { resizeSplit, equalizeSplit } = usePanes()
  const container = useRef<HTMLDivElement>(null)
  // Shares while a gap is being dragged: drawn live, written once on release.
  const [draft, setDraft] = useState<readonly number[] | null>(null)
  const sizes = draft ?? node.sizes
  const row = node.axis === 'row'

  const startResize = (index: number, event: ReactPointerEvent<HTMLDivElement>): void => {
    const box = container.current?.getBoundingClientRect()
    if (box === undefined) {
      return
    }
    const handle = event.currentTarget
    const total = (row ? box.width : box.height) - GAP_PX * (node.children.length - 1)
    if (total <= 0) {
      return
    }
    const start = row ? event.clientX : event.clientY
    const initial = [...node.sizes]
    const pair = initial[index]! + initial[index + 1]!
    const minimum = Math.min(MIN_PANE_PX / total, pair / 2)
    let latest: number[] = initial
    try {
      handle.setPointerCapture(event.pointerId)
    } catch {
      // A synthetic pointerdown (tests) names no live pointer to capture.
    }
    const onMove = (move: PointerEvent): void => {
      const moved = ((row ? move.clientX : move.clientY) - start) / total
      const before = Math.max(minimum, Math.min(pair - minimum, initial[index]! + moved))
      latest = initial.map((size, position) =>
        position === index ? before : position === index + 1 ? pair - before : size,
      )
      setDraft(latest)
    }
    // Every way a drag can end tears the same listeners down: a pointerup, a
    // gesture the OS claims (pointercancel), or capture lost some other way.
    const stop = (): void => {
      handle.removeEventListener('pointermove', onMove)
      handle.removeEventListener('pointerup', stop)
      handle.removeEventListener('pointercancel', stop)
      handle.removeEventListener('lostpointercapture', stop)
      setDraft(null)
      if (latest !== initial) {
        resizeSplit(node.id, latest)
      }
    }
    handle.addEventListener('pointermove', onMove)
    handle.addEventListener('pointerup', stop)
    handle.addEventListener('pointercancel', stop)
    handle.addEventListener('lostpointercapture', stop)
  }

  return (
    <div
      ref={container}
      data-testid="split-node"
      data-axis={node.axis}
      className={cn('flex min-h-0 min-w-0 flex-1', !row && 'flex-col')}
    >
      {node.children.map((child, index) => (
        <SplitChild
          key={child.id}
          share={sizes[index] ?? 1}
          gapBefore={index > 0}
          row={row}
          onResizeStart={(event) => {
            startResize(index - 1, event)
          }}
          onEqualize={equalizeSplit}
        >
          <SplitNode node={child} railPane={railPane} />
        </SplitChild>
      ))}
    </div>
  )
}

function SplitChild({
  share,
  gapBefore,
  row,
  onResizeStart,
  onEqualize,
  children,
}: {
  share: number
  gapBefore: boolean
  row: boolean
  onResizeStart: (event: ReactPointerEvent<HTMLDivElement>) => void
  onEqualize: () => void
  children: ReactElement
}): ReactElement {
  return (
    <>
      {gapBefore ? (
        <div
          role="separator"
          aria-orientation={row ? 'vertical' : 'horizontal'}
          aria-label={row ? 'Resize panes side by side' : 'Resize stacked panes'}
          onPointerDown={onResizeStart}
          onDoubleClick={onEqualize}
          className={cn(
            'shrink-0 touch-none',
            row ? 'w-2 cursor-col-resize' : 'h-2 cursor-row-resize',
          )}
        />
      ) : null}
      <div
        className="flex min-h-0 min-w-0"
        style={{ flexGrow: share, flexShrink: 1, flexBasis: 0 }}
      >
        {children}
      </div>
    </>
  )
}

interface SplitPaneProps {
  id: string
  nearestRail: boolean
}

/**
 * One pane of a split tab: its own router history, focused daily day and
 * Find session, bound to the pane's stores so everything inside addresses
 * this pane. Pointer or keyboard focus anywhere inside makes it the focused
 * pane, which is what the chrome (sidebar, palette, context rail) follows.
 */
export const SplitPane = memo(function SplitPane({
  id,
  nearestRail,
}: SplitPaneProps): ReactElement {
  const panes = usePanes()
  const handle = panes.paneHandle(id)
  const active = panes.activePane.id === id
  const { setActivePane } = panes
  useEffect(() => handle.router.connect(), [handle])
  const activate = useCallback(() => {
    if (!active) {
      setActivePane(id)
    }
  }, [active, id, setActivePane])

  return (
    <PaneScope id={id}>
      <RouterProvider store={handle.router}>
        <FocusedDailyProvider store={handle.focusedDaily}>
          <FocusedDailyArrivalReset />
          <SplitPaneTabs paneId={id}>
            <NoteFindProvider>
              <div
                data-testid="split-pane"
                data-active={active ? 'true' : undefined}
                onPointerDownCapture={activate}
                onFocusCapture={activate}
                className="flex min-h-0 min-w-0 flex-1 flex-col"
              >
                <PaneCard paneId={id} active={active} nearestRail={nearestRail} />
              </div>
            </NoteFindProvider>
          </SplitPaneTabs>
        </FocusedDailyProvider>
      </RouterProvider>
    </PaneScope>
  )
})

/**
 * A split pane's tab model: the one page it shows, no tabs of its own (the
 * window's list holds the split), and ⌘W closing the pane. It also records
 * each page the pane arrives at into the split, so a relaunch reopens it.
 */
function SplitPaneTabs({
  paneId,
  children,
}: {
  paneId: string
  children: ReactNode
}): ReactElement {
  const { recordPanePage, closePane } = usePanes()
  const { route, navigate } = useRouter()
  const chatSession = useOptionalChatSession()
  const conversationId = chatSession?.activeConversationId ?? null
  const page = useMemo(() => openTabForRoute(route, conversationId), [route, conversationId])

  useEffect(() => {
    recordPanePage(paneId, route, page)
  }, [recordPanePage, paneId, route, page])

  const value = useMemo(
    (): OpenTabsValue => ({
      ...INERT_OPEN_TABS,
      activeTab: page,
      activePath: page?.kind === 'note' ? page.path : null,
      activateTab: (tab) => {
        navigate(routeForOpenTab(tab))
      },
      closeTab: () => {
        closePane(paneId)
      },
      closeActiveTab: () => {
        closePane(paneId)
      },
    }),
    [page, navigate, closePane, paneId],
  )
  return <OpenTabsValueProvider value={value}>{children}</OpenTabsValueProvider>
}

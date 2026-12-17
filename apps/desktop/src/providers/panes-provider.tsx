import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  type ReactElement,
  type ReactNode,
} from 'react'
import {
  closeSplitPane,
  directionToward,
  equalizeSplit as equalizeSplitTab,
  findPaneLeaf,
  findSplitTab,
  focusSplitPane,
  moveSplitPaneToTab,
  neighbourPane,
  paneLeaves,
  resizeSplitNode,
  setSplitPanePage,
  splitPageTab,
  splitPaneHolding,
  splitPages,
  splitSplitPane,
  swapSplitPane,
  type OpenPageTab,
  type OpenSplitTab,
  type PaneDirection,
  type PaneSide,
  type WorkspaceTabs,
} from '@kore/core'
import { useGraph } from '@/providers/graph-provider'
import type { NoteFindActions } from '@/providers/note-find-provider'
import { openTabForRoute, routeForOpenTab, tabKey } from '@/providers/open-tab'
import { useUpdateWorkspaceLayout, useWorkspaceLayout } from '@/providers/workspace-layout-provider'
import { routesEqual, type Route } from '@/routing/route'
import {
  createPaneHandle,
  MAIN_PANE_ID,
  PanesContext,
  type PaneDropZone,
  type PanesValue,
  type WorkspacePaneHandle,
} from './panes-context'

export * from './panes-context'

/**
 * The workspace's panes (free tiling, Mario 2026-12-17). The window shows one
 * tab at a time in its main pane; a split is a tab too (Arc style), whose
 * panes tile freely, each showing one page with its own history. The layout
 * itself is the graph's persisted tab list (`@kore/core` split-tabs keeps its
 * rules); the live stores behind each pane (router history, focused daily
 * day) are created here and live as long as their pane does.
 *
 * One rule holds across every gesture: a page is on screen in one place
 * only. Each pane's router asks this provider before it arrives anywhere,
 * and a page another pane already shows goes to that pane instead, so two
 * editor sessions never open on one file.
 */

interface PanesProviderProps {
  /** The main pane's launch route; defaults to today. */
  initialRoute?: Route | undefined
  children: ReactNode
}

function newId(prefix: string): string {
  return `${prefix}-${crypto.randomUUID()}`
}

/** Where the main pane goes when the split it showed is gone: the active tab, else today. */
function activeTabRoute(workspace: WorkspaceTabs): Route {
  const active = workspace.tabs.find((tab) => tabKey(tab) === workspace.activeKey)
  return active === undefined || active.kind === 'split'
    ? { kind: 'today' }
    : routeForOpenTab(active)
}

type PaneHolder = NonNullable<ReturnType<typeof splitPaneHolding>>

/**
 * The split pane already showing the page `route` arrives at. A chat route
 * names no conversation: the window has one chat session, so a pane
 * showing any chat holds it.
 */
function paneHoldingRoute(workspace: WorkspaceTabs, route: Route): PaneHolder | null {
  const page =
    route.kind === 'chat'
      ? workspace.tabs
          .flatMap((tab) => (tab.kind === 'split' ? splitPages(tab) : []))
          .find((shown) => shown.kind === 'chat')
      : openTabForRoute(route)
  return page === undefined || page === null ? null : splitPaneHolding(workspace, tabKey(page))
}

export function PanesProvider({ initialRoute, children }: PanesProviderProps): ReactElement {
  const { graph } = useGraph()
  const root = graph?.root ?? null
  const stored = useWorkspaceLayout(root)
  const updateLayout = useUpdateWorkspaceLayout()

  // Read inside callbacks instead of depended on: `stored` is rewritten on
  // every navigation, and depending on it would give every callback a new
  // identity per page change.
  const storedRef = useRef(stored)
  storedRef.current = stored

  const [main] = useState(() => createPaneHandle(MAIN_PANE_ID, initialRoute))
  const mainRoute = useSyncExternalStore(
    main.router.subscribe,
    () => main.router.getSnapshot().route,
  )
  const splitId = mainRoute.kind === 'split' ? mainRoute.id : null
  const split = splitId === null ? null : findSplitTab(stored, splitId)

  const handles = useRef(new Map<string, WorkspacePaneHandle>())
  const findActions = useRef(new Map<string, NoteFindActions>())
  const [zoom, setZoom] = useState<{ split: string; pane: string } | null>(null)
  const zoomed =
    zoom !== null &&
    split !== null &&
    zoom.split === split.id &&
    findPaneLeaf(split.tree, zoom.pane) !== null
      ? zoom.pane
      : null

  /**
   * Apply one change to the graph's tabs, then hand what it produced to
   * `then`: at once, or once the stored layout has loaded when the change
   * queued behind it. Without a graph nothing happens.
   */
  const write = useCallback(
    (
      change: (workspace: WorkspaceTabs) => WorkspaceTabs,
      then?: (next: WorkspaceTabs) => void,
    ): void => {
      if (root === null) {
        return
      }
      let applied: WorkspaceTabs | null = null
      let returned = false
      updateLayout(root, (workspace) => {
        const next = change(workspace)
        if (returned) {
          // Replayed once the stored layout loaded, inside the store's own
          // update: follow it up after the store is done.
          queueMicrotask(() => then?.(next))
        } else {
          applied = next
        }
        return next
      })
      returned = true
      if (applied !== null) {
        then?.(applied)
      }
    },
    [root, updateLayout],
  )

  /** Bring a split pane on screen and focus it, arriving at `route` there. */
  const showPane = useCallback(
    (targetSplit: string, paneId: string, route: Route | null) => {
      write((workspace) => focusSplitPane(workspace, targetSplit, paneId))
      const snapshot = main.router.getSnapshot().route
      if (snapshot.kind !== 'split' || snapshot.id !== targetSplit) {
        main.router.navigate({ kind: 'split', id: targetSplit })
      }
      const pane = handles.current.get(paneId)
      if (
        route !== null &&
        pane !== undefined &&
        !routesEqual(pane.router.getSnapshot().route, route)
      ) {
        pane.router.navigate(route)
      }
    },
    [main, write],
  )

  // The one-page rule, asked by every pane's router before it arrives: a page
  // a split pane already shows is focused there (and arrives there) instead.
  const intercept = useCallback(
    (paneId: string, route: Route): boolean => {
      const holder = paneHoldingRoute(storedRef.current, route)
      if (holder === null || holder.pane === paneId) {
        return false
      }
      showPane(holder.split.id, holder.pane, route)
      return true
    },
    [showPane],
  )
  const interceptRef = useRef(intercept)
  interceptRef.current = intercept

  const createHandle = useCallback((id: string, route: Route): WorkspacePaneHandle => {
    const handle = createPaneHandle(id, route)
    handle.router.setIntercept((target) => interceptRef.current(id, target))
    handles.current.set(id, handle)
    return handle
  }, [])

  const paneHandle = useCallback(
    (id: string): WorkspacePaneHandle => {
      if (id === MAIN_PANE_ID) {
        return main
      }
      const existing = handles.current.get(id)
      if (existing !== undefined) {
        return existing
      }
      // A pane restored from disk (or one whose split came back) reopens its
      // page, or the launcher when it was still empty.
      const holder = storedRef.current.tabs.flatMap((tab) =>
        tab.kind === 'split' ? [findPaneLeaf(tab.tree, id)] : [],
      )[0]
      const page = holder?.page ?? null
      return createHandle(id, page === null ? { kind: 'launcher' } : routeForOpenTab(page))
    },
    [main, createHandle],
  )

  useEffect(() => {
    main.router.setIntercept((target) => interceptRef.current(MAIN_PANE_ID, target))
    const disconnect = main.router.connect()
    return () => {
      main.router.setIntercept(null)
      disconnect()
    }
  }, [main])

  // A split route whose tab is gone (closed from another surface) leaves the
  // main pane on the active tab, else today.
  useEffect(() => {
    if (splitId === null || split !== null || root === null) {
      return
    }
    main.router.navigate(activeTabRoute(stored))
  }, [splitId, split, stored, root, main])

  // Drop the stores of panes no split holds anymore.
  useEffect(() => {
    const live = new Set(
      stored.tabs.flatMap((tab) =>
        tab.kind === 'split' ? paneLeaves(tab.tree).map((leaf) => leaf.id) : [],
      ),
    )
    for (const id of handles.current.keys()) {
      if (!live.has(id)) {
        handles.current.get(id)?.router.setIntercept(null)
        handles.current.delete(id)
        findActions.current.delete(id)
      }
    }
  }, [stored])

  const activePane = split === null ? main : paneHandle(zoomed ?? split.activePane)

  /** The split on screen, read at call time. */
  const currentSplit = useCallback((): OpenSplitTab | null => {
    const current = main.router.getSnapshot().route
    return current.kind === 'split' ? findSplitTab(storedRef.current, current.id) : null
  }, [main])

  /**
   * Put `page` (shown at `route`; null: the launcher) on `side` of `target`:
   * a node of the split on screen, or the main pane, whose page and the new
   * one then become a split tab.
   */
  const openBeside = useCallback(
    (target: string, side: PaneSide, page: OpenPageTab | null, route: Route) => {
      const pane = newId('pane')
      const node = newId('node')
      const onScreen = currentSplit()
      if (onScreen === null) {
        // The main pane's page, which the new one joins in a split.
        const { tabs, activeKey } = storedRef.current
        const shown = tabs.find((tab) => tabKey(tab) === activeKey)
        if (shown === undefined || shown.kind === 'split') {
          main.router.navigate(route)
          return
        }
        const pageKey = tabKey(shown)
        const ids = { split: newId('split'), firstPane: newId('pane'), pane, node }
        createHandle(ids.firstPane, main.router.getSnapshot().route)
        createHandle(pane, route)
        write(
          (workspace) => splitPageTab(workspace, pageKey, side, page, ids),
          (next) => {
            if (findSplitTab(next, ids.split) !== null) {
              main.router.navigate({ kind: 'split', id: ids.split })
            }
          },
        )
        return
      }
      createHandle(pane, route)
      write((workspace) =>
        splitSplitPane(workspace, onScreen.id, target, side, page, { pane, node }),
      )
    },
    [main, currentSplit, createHandle, write],
  )

  /** Focus the pane that already shows a page, arriving at `route` there. */
  const focusHolder = useCallback(
    (holder: PaneHolder | null, route: Route): boolean => {
      if (holder === null) {
        return false
      }
      showPane(holder.split.id, holder.pane, route)
      return true
    },
    [showPane],
  )

  /** Whether `page` is the one the main pane shows (no split on screen). */
  const isMainPage = useCallback(
    (page: OpenPageTab): boolean =>
      currentSplit() === null && tabKey(page) === storedRef.current.activeKey,
    [currentSplit],
  )

  const openInPane = useCallback(
    (route: Route, { from, placement = 'right' }: { from: string; placement?: PaneSide }) => {
      if (focusHolder(paneHoldingRoute(storedRef.current, route), route)) {
        return
      }
      const page = openTabForRoute(route)
      if (page !== null && isMainPage(page)) {
        return
      }
      const onScreen = currentSplit()
      if (onScreen !== null && from !== MAIN_PANE_ID) {
        // The pane already sitting on that side takes the page.
        const neighbour = neighbourPane(onScreen.tree, from, directionToward(placement))
        if (neighbour !== null) {
          paneHandle(neighbour).router.navigate(route)
          write((workspace) => focusSplitPane(workspace, onScreen.id, neighbour))
          return
        }
      }
      openBeside(from, placement, page, route)
    },
    [focusHolder, isMainPage, currentSplit, paneHandle, write, openBeside],
  )

  const splitPane = useCallback(
    (id: string, side: PaneSide) => {
      openBeside(id, side, null, { kind: 'launcher' })
    },
    [openBeside],
  )

  const dropPage = useCallback(
    (page: OpenPageTab, { nodeId, zone }: { nodeId: string; zone: PaneDropZone }) => {
      const route = routeForOpenTab(page)
      if (zone === 'center') {
        paneHandle(nodeId).router.navigate(route)
        return
      }
      // The one-page rule: the pane showing it is focused instead.
      if (focusHolder(splitPaneHolding(storedRef.current, tabKey(page)), route)) {
        return
      }
      if (isMainPage(page)) {
        // The page on screen gets an empty pane beside it.
        splitPane(nodeId, zone)
        return
      }
      openBeside(nodeId, zone, page, route)
    },
    [paneHandle, focusHolder, isMainPage, splitPane, openBeside],
  )

  /**
   * Apply one change to the split on screen. When the change moves the
   * window off it (the split settled into a page, or a pane left as its own
   * tab), the main pane follows to the tab now active.
   */
  const changeSplit = useCallback(
    (change: (workspace: WorkspaceTabs, splitId: string) => WorkspaceTabs) => {
      const onScreen = currentSplit()
      if (onScreen === null) {
        return
      }
      write(
        (workspace) => change(workspace, onScreen.id),
        (next) => {
          if (next.activeKey !== tabKey(onScreen)) {
            main.router.navigate(activeTabRoute(next))
          }
        },
      )
    },
    [main, currentSplit, write],
  )

  const setActivePane = useCallback(
    (id: string) => {
      changeSplit((workspace, splitId) => focusSplitPane(workspace, splitId, id))
    },
    [changeSplit],
  )

  const recordPanePage = useCallback(
    (paneId: string, route: Route, page: OpenPageTab | null) => {
      if (page === null && route.kind !== 'launcher') {
        return // a route with no page of its own leaves the pane's page as it was
      }
      changeSplit((workspace, splitId) => setSplitPanePage(workspace, splitId, paneId, page))
    },
    [changeSplit],
  )

  const closePane = useCallback(
    (id: string) => {
      changeSplit((workspace, splitId) => closeSplitPane(workspace, splitId, id))
    },
    [changeSplit],
  )

  const movePaneToTab = useCallback(
    (id: string) => {
      changeSplit((workspace, splitId) => moveSplitPaneToTab(workspace, splitId, id))
    },
    [changeSplit],
  )

  const swapPane = useCallback(
    (id: string) => {
      changeSplit((workspace, splitId) => swapSplitPane(workspace, splitId, id))
    },
    [changeSplit],
  )

  const toggleZoom = useCallback(
    (id: string) => {
      const onScreen = currentSplit()
      if (onScreen === null) {
        return
      }
      setZoom((current) =>
        current?.split === onScreen.id && current.pane === id
          ? null
          : { split: onScreen.id, pane: id },
      )
      changeSplit((workspace, splitId) => focusSplitPane(workspace, splitId, id))
    },
    [currentSplit, changeSplit, setZoom],
  )

  const resizeSplit = useCallback(
    (nodeId: string, sizes: readonly number[]) => {
      changeSplit((workspace, splitId) => resizeSplitNode(workspace, splitId, nodeId, sizes))
    },
    [changeSplit],
  )

  const equalizeSplit = useCallback(() => {
    changeSplit(equalizeSplitTab)
  }, [changeSplit])

  // The resolved active pane, read by callbacks that must stay stable.
  const activeIdRef = useRef(activePane.id)
  useEffect(() => {
    activeIdRef.current = activePane.id
  })

  const focusPane = useCallback(
    (direction: PaneDirection) => {
      const onScreen = currentSplit()
      const next =
        onScreen === null ? null : neighbourPane(onScreen.tree, activeIdRef.current, direction)
      if (next !== null) {
        setZoom(null)
        changeSplit((workspace, splitId) => focusSplitPane(workspace, splitId, next))
      }
    },
    [currentSplit, changeSplit, setZoom],
  )

  const registerFindActions = useCallback((id: string, actions: NoteFindActions | null) => {
    if (actions === null) {
      findActions.current.delete(id)
    } else {
      findActions.current.set(id, actions)
    }
  }, [])

  const activeFindActions = useCallback(
    () => findActions.current.get(activeIdRef.current) ?? null,
    [],
  )

  const value = useMemo<PanesValue>(
    () => ({
      main,
      split,
      zoomed,
      activePane,
      paneHandle,
      setActivePane,
      openInPane,
      splitPane,
      dropPage,
      recordPanePage,
      closePane,
      toggleZoom,
      swapPane,
      movePaneToTab,
      resizeSplit,
      equalizeSplit,
      focusPane,
      registerFindActions,
      activeFindActions,
    }),
    [
      main,
      split,
      zoomed,
      activePane,
      paneHandle,
      setActivePane,
      openInPane,
      splitPane,
      dropPage,
      recordPanePage,
      closePane,
      toggleZoom,
      swapPane,
      movePaneToTab,
      resizeSplit,
      equalizeSplit,
      focusPane,
      registerFindActions,
      activeFindActions,
    ],
  )

  return <PanesContext value={value}>{children}</PanesContext>
}

import {
  createContext,
  use,
  useCallback,
  useEffect,
  useMemo,
  type ReactElement,
  type ReactNode,
} from 'react'
import {
  closePages,
  mapPaneLeaves,
  type OpenPageTab,
  type OpenTab,
  type WorkspaceTabs,
} from '@kore/core'
import { onChatConversationDeleted } from '@/lib/chat-events'
import { onNoteMoved, withMovedPath } from '@/lib/note-moves'
import { useOptionalChatSession } from '@/providers/chat-provider'
import { useGraph } from '@/providers/graph-provider'
import { useOptionalPanes } from '@/providers/panes-provider'
import {
  openTabForRoute,
  routeForOpenTab,
  tabKey,
  tabsEqual,
  tabStateEqual,
  updateOpenTabRoute,
} from '@/providers/open-tab'
import { useUpdateWorkspaceLayout, useWorkspaceLayout } from '@/providers/workspace-layout-provider'
import { useRouter } from '@/routing/router'

/**
 * The open-tabs model behind both tab surfaces (the strip over the note pane
 * and the sidebar's Open section — design options A + B). One ordered list of
 * open tabs for the window, persisted in the graph's workspace layout so a
 * relaunch restores the session. A split is one of these tabs (Arc style):
 * its panes keep their own pages, see `PanesProvider`. Notes and conversations
 * have distinct identities; workspace pages are singleton tabs whose latest
 * route payload is retained. Settings is a full-page workspace and is not a
 * tab.
 */

export interface OpenTabsValue {
  /** Open tabs in strip order (pinned first). */
  tabs: OpenTab[]
  /** The tab the current route addresses, or null for excluded note routes. */
  activeTab: OpenTab | null
  /** The note path the current route addresses, or null. */
  activePath: string | null
  /** Navigate to a tab's note or screen. */
  activateTab: (tab: OpenTab) => void
  /** Close a tab; closing the active one moves to its neighbor, else Daily. */
  closeTab: (tab: OpenTab) => void
  /** Pin/unpin a tab (pinned tabs collapse to an icon, leading the strip). */
  togglePin: (tab: OpenTab) => void
  /**
   * Drop `tab` at `target`'s strip position (drag reorder). Works in strip
   * coordinates; since the strip regroups pinned-first on read, a drop
   * across the pin boundary clamps to the tab's own group edge.
   */
  moveTab: (tab: OpenTab, target: OpenTab) => void
  /** Drop a note tab that no longer resolves (rename/delete healing). */
  pruneTab: (path: string) => void
  /** Cycle across open tabs; wraps at the ends. */
  nextTab: () => void
  previousTab: () => void
  /** Close the active tab (`⌘W`). */
  closeActiveTab: () => void
  /** Close every unpinned tab except `tab`; pinned tabs always survive. */
  closeOtherTabs: (tab: OpenTab) => void
  /** Close every unpinned tab after `tab` in strip order. */
  closeTabsToRight: (tab: OpenTab) => void
  /** Close every unpinned tab, same empty-pane/Daily fallback as `closeTab`. */
  closeAllTabs: () => void
}

/**
 * Safe defaults so surfaces (and their tests) render without the provider:
 * no tabs, every action inert.
 */
const EMPTY: OpenTabsValue = {
  tabs: [],
  activeTab: null,
  activePath: null,
  activateTab: () => {},
  closeTab: () => {},
  togglePin: () => {},
  moveTab: () => {},
  pruneTab: () => {},
  nextTab: () => {},
  previousTab: () => {},
  closeActiveTab: () => {},
  closeOtherTabs: () => {},
  closeTabsToRight: () => {},
  closeAllTabs: () => {},
}

const OpenTabsContext = createContext<OpenTabsValue>(EMPTY)

/** A page tab, or every page of a split, after a note move. */
function followMove(tab: OpenTab, from: string, to: string): OpenTab | null {
  if (tab.kind !== 'split') {
    return withMovedPath(tab, from, to)
  }
  let changed = false
  const tree = mapPaneLeaves(tab.tree, (leaf) => {
    const page = leaf.page === null ? null : withMovedPath(leaf.page, from, to)
    if (page === null) {
      return leaf
    }
    changed = true
    return { ...leaf, page }
  })
  return changed ? { ...tab, tree } : null
}

/** Strip order: pinned first (stable within each group). */
function stripOrder(tabs: OpenTab[]): OpenTab[] {
  return [...tabs.filter((tab) => tab.pinned), ...tabs.filter((tab) => !tab.pinned)]
}

function createDailyTab(): OpenTab {
  return { kind: 'surface', surface: 'daily', date: null, pinned: false }
}

/** The tabs a bulk close would drop: unpinned tabs matching `predicate` — pinned tabs always survive. */
function closableTabs(tabs: OpenTab[], predicate: (tab: OpenTab) => boolean): OpenTab[] {
  return tabs.filter((tab) => !tab.pinned && predicate(tab))
}

export function OpenTabsProvider({
  mirror = false,
  children,
}: {
  /**
   * A second binding that only reads: the chrome's, for the palette's tab
   * commands and the context rail. The main pane's binding owns every write,
   * so a visited route is recorded once and a healing event fires once.
   */
  mirror?: boolean
  children: ReactNode
}): ReactElement {
  const { graph } = useGraph()
  const { route, navigate } = useRouter()
  const chatSession = useOptionalChatSession()
  const panes = useOptionalPanes()
  const activeConversationId = chatSession?.activeConversationId ?? null
  const openConversation = chatSession?.openConversation

  const root = graph?.root ?? null
  const stored = useWorkspaceLayout(root)
  const updateLayout = useUpdateWorkspaceLayout()
  const tabs = useMemo(() => stripOrder(stored.tabs), [stored])

  // Every write goes through this: read the graph's list, mutate, store it
  // back under the graph root; other graphs' sessions stay untouched.
  // Returning the same list means "no change" and writes nothing.
  // `activeKey` is passed only by the route effect, which is the one place
  // that knows which tab is on screen; every other write keeps the stored key.
  const updateTabs = useCallback(
    (mutate: (tabs: OpenTab[]) => OpenTab[], activeKey?: string) => {
      if (root === null) {
        return
      }
      updateLayout(root, (workspace): WorkspaceTabs => {
        const next = mutate(workspace.tabs)
        const nextActiveKey = activeKey ?? workspace.activeKey
        // Element-wise check: a filter that dropped nothing or a map that
        // changed nothing is a no-op, and no-op layout writes churn
        // subscribers.
        const tabsUnchanged =
          next === workspace.tabs ||
          (next.length === workspace.tabs.length &&
            next.every((tab, index) => tab === workspace.tabs[index]))
        if (tabsUnchanged && nextActiveKey === workspace.activeKey) {
          return workspace
        }
        return { tabs: next, activeKey: nextActiveKey }
      })
    },
    [root, updateLayout],
  )

  // A split route names its tab; any other route opens or finds a page tab.
  const routeTab = openTabForRoute(route, activeConversationId)
  const routeTabKey =
    route.kind === 'split' ? `split:${route.id}` : routeTab === null ? null : tabKey(routeTab)
  const activeTab =
    routeTabKey === null ? null : (tabs.find((tab) => tabKey(tab) === routeTabKey) ?? routeTab)
  const activePath = activeTab?.kind === 'note' ? activeTab.path : null

  // Every visited route becomes or updates one tab. Functional updates keep
  // rapid navigations and mutable singleton payloads (date/tag/query) intact.
  useEffect(() => {
    if (mirror) {
      return
    }
    if (route.kind === 'split') {
      // The split's own tab is already in the list; only the focus moves.
      updateTabs((current) => current, `split:${route.id}`)
      return
    }
    const incoming = openTabForRoute(route, activeConversationId)
    if (incoming === null) {
      return
    }
    updateTabs((current) => {
      const existing = current.find((tab) => tabsEqual(tab, incoming))
      if (existing === undefined) {
        return [...current, incoming]
      }
      const updated = updateOpenTabRoute(existing, incoming)
      return tabStateEqual(existing, updated)
        ? current
        : current.map((tab) => (tabsEqual(tab, incoming) ? updated : tab))
    }, tabKey(incoming))
  }, [route, activeConversationId, mirror, updateTabs])

  const activateTab = useCallback(
    (tab: OpenTab) => {
      // A note tab comes back where it was left, even when its page had to
      // be built again since (it left the pane's warm set). The Daily tab
      // keeps arriving fresh: its day takes the caret, ready to capture.
      const show = (): void =>
        navigate(routeForOpenTab(tab), { restoreSurface: tab.kind === 'note' })
      if (
        tab.kind === 'chat' &&
        tab.conversationId !== activeConversationId &&
        openConversation !== undefined
      ) {
        void openConversation(tab.conversationId).then(show)
        return
      }
      show()
    },
    [activeConversationId, navigate, openConversation],
  )

  const closeTab = useCallback(
    (tab: OpenTab) => {
      if (activeTab !== null && tabsEqual(tab, activeTab)) {
        // Move off the tab before dropping it: its strip neighbor, else Daily.
        const index = tabs.findIndex((open) => tabsEqual(open, tab))
        const neighbor = tabs[index + 1] ?? tabs[index - 1]
        if (neighbor !== undefined) {
          activateTab(neighbor)
        } else {
          navigate({ kind: 'today' })
        }
      }
      updateTabs((current) => {
        const remaining = current.filter((open) => !tabsEqual(open, tab))
        return remaining.length === 0 ? [createDailyTab()] : remaining
      })
    },
    [activeTab, tabs, activateTab, navigate, updateTabs],
  )

  const togglePin = useCallback(
    (tab: OpenTab) => {
      updateTabs((current) =>
        current.map((open) => (tabsEqual(open, tab) ? { ...open, pinned: !open.pinned } : open)),
      )
    },
    [updateTabs],
  )

  const moveTab = useCallback(
    (tab: OpenTab, target: OpenTab) => {
      updateTabs((current) => {
        // Work in strip coordinates — that is the order the user dragged in.
        // The moved array becomes the stored order; `stripOrder` on read
        // regroups pinned-first, so both groups keep their dragged order and
        // a cross-group drop settles at the tab's own group boundary.
        const ordered = stripOrder(current)
        const from = ordered.findIndex((open) => tabsEqual(open, tab))
        const to = ordered.findIndex((open) => tabsEqual(open, target))
        if (from === -1 || to === -1 || from === to) {
          return current
        }
        const next = [...ordered]
        const [moved] = next.splice(from, 1)
        next.splice(to, 0, moved!)
        return next
      })
    },
    [updateTabs],
  )

  /** Close pages that stopped existing: their own tabs and the split panes showing them. */
  const closeGonePages = useCallback(
    (gone: (page: OpenPageTab) => boolean) => {
      if (root !== null) {
        updateLayout(root, (workspace) => closePages(workspace, gone))
      }
    },
    [root, updateLayout],
  )

  const pruneTab = useCallback(
    (path: string) => {
      closeGonePages((page) => page.kind === 'note' && page.path === path)
    },
    [closeGonePages],
  )

  useEffect(() => {
    if (mirror) {
      return
    }
    return onNoteMoved((from, to) => {
      updateTabs((current) => {
        const moved = current.find((tab) => tab.kind === 'note' && tab.path === from)
        const target = current.find((tab) => tab.kind === 'note' && tab.path === to)
        if (moved !== undefined && target !== undefined) {
          return current
            .filter((tab) => tab !== moved)
            .map((tab) =>
              tab === target && moved.pinned && !target.pinned ? { ...target, pinned: true } : tab,
            )
        }
        let changed = false
        const next = current.map((tab) => {
          const followed = followMove(tab, from, to)
          if (followed === null) {
            return tab
          }
          changed = true
          return followed
        })
        return changed ? next : current
      })
    })
  }, [mirror, updateTabs])

  useEffect(() => {
    if (mirror) {
      return
    }
    return onChatConversationDeleted((conversationId) => {
      const deleted = tabs.find(
        (tab) => tab.kind === 'chat' && tab.conversationId === conversationId,
      )
      if (deleted !== undefined) {
        closeTab(deleted)
      }
      // A split pane showing it closes too.
      closeGonePages((page) => page.kind === 'chat' && page.conversationId === conversationId)
    })
  }, [mirror, tabs, closeTab, closeGonePages])

  const cycle = useCallback(
    (step: 1 | -1) => {
      if (tabs.length === 0) {
        navigate({ kind: 'today' })
        return
      }
      const current =
        activeTab === null ? -1 : tabs.findIndex((entry) => tabsEqual(entry, activeTab))
      const nextIndex =
        current === -1
          ? step === 1
            ? 0
            : tabs.length - 1
          : (current + step + tabs.length) % tabs.length
      activateTab(tabs[nextIndex]!)
    },
    [tabs, activeTab, activateTab, navigate],
  )

  const nextTab = useCallback(() => {
    cycle(1)
  }, [cycle])
  const previousTab = useCallback(() => {
    cycle(-1)
  }, [cycle])

  const closeActiveTab = useCallback(() => {
    // ⌘W in a split closes the pane you are in, not every pane at once.
    if (activeTab?.kind === 'split' && panes !== null) {
      panes.closePane(panes.activePane.id)
      return
    }
    if (activeTab !== null) {
      closeTab(activeTab)
    }
  }, [activeTab, panes, closeTab])

  /** Closes `toClose`, activating `fallback` first if it removed the active tab. */
  const closeMany = useCallback(
    (toClose: OpenTab[], fallback: () => void) => {
      if (toClose.length === 0) {
        return
      }
      if (activeTab !== null && toClose.some((open) => tabsEqual(open, activeTab))) {
        fallback()
      }
      updateTabs((current) =>
        current.filter((open) => !toClose.some((closed) => tabsEqual(closed, open))),
      )
    },
    [activeTab, updateTabs],
  )

  const closeOtherTabs = useCallback(
    (tab: OpenTab) => {
      closeMany(
        closableTabs(tabs, (open) => !tabsEqual(open, tab)),
        () => {
          activateTab(tab)
        },
      )
    },
    [tabs, activateTab, closeMany],
  )

  const closeTabsToRight = useCallback(
    (tab: OpenTab) => {
      const index = tabs.findIndex((open) => tabsEqual(open, tab))
      const after = index === -1 ? [] : tabs.slice(index + 1)
      closeMany(
        closableTabs(after, () => true),
        () => {
          activateTab(tab)
        },
      )
    },
    [tabs, activateTab, closeMany],
  )

  const closeAllTabs = useCallback(() => {
    const toClose = closableTabs(tabs, () => true)
    if (toClose.length === 0) {
      return
    }
    const remaining = tabs.filter((open) => !toClose.some((closed) => tabsEqual(closed, open)))
    if (activeTab !== null && toClose.some((open) => tabsEqual(open, activeTab))) {
      if (remaining.length > 0) {
        activateTab(remaining[0]!)
      } else {
        navigate({ kind: 'today' })
      }
    }
    updateTabs((current) => {
      const next = current.filter((open) => !toClose.some((closed) => tabsEqual(closed, open)))
      return next.length === 0 ? [createDailyTab()] : next
    })
  }, [tabs, activeTab, activateTab, navigate, updateTabs])

  const value = useMemo(
    (): OpenTabsValue => ({
      tabs,
      activeTab,
      activePath,
      activateTab,
      closeTab,
      togglePin,
      moveTab,
      pruneTab,
      nextTab,
      previousTab,
      closeActiveTab,
      closeOtherTabs,
      closeTabsToRight,
      closeAllTabs,
    }),
    [
      tabs,
      activeTab,
      activePath,
      activateTab,
      closeTab,
      togglePin,
      moveTab,
      pruneTab,
      nextTab,
      previousTab,
      closeActiveTab,
      closeOtherTabs,
      closeTabsToRight,
      closeAllTabs,
    ],
  )

  return <OpenTabsContext value={value}>{children}</OpenTabsContext>
}

/** The open-tabs model; safe no-op defaults outside the provider. */
export function useOpenTabs(): OpenTabsValue {
  return use(OpenTabsContext)
}

/** Every action inert, no tabs: the base a split pane builds its own value on. */
export const INERT_OPEN_TABS: OpenTabsValue = EMPTY

/**
 * A fixed tab model for one subtree. A split pane shows one page and holds
 * no tabs of its own (the window's list holds the split), so it provides the
 * page it shows and routes ⌘W to closing itself.
 */
export function OpenTabsValueProvider({
  value,
  children,
}: {
  value: OpenTabsValue
  children: ReactNode
}): ReactElement {
  return <OpenTabsContext value={value}>{children}</OpenTabsContext>
}

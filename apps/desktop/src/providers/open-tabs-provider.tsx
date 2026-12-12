import {
  createContext,
  use,
  useCallback,
  useEffect,
  useMemo,
  type ReactElement,
  type ReactNode,
} from 'react'
import type { OpenPane, OpenTab } from '@kore/core'
import { onChatConversationDeleted } from '@/lib/chat-events'
import { onNoteMoved, withMovedPath } from '@/lib/note-moves'
import { useOptionalChatSession } from '@/providers/chat-provider'
import { useGraph } from '@/providers/graph-provider'
import { findPane, MAIN_COLUMN_ID } from '@/providers/pane-layout'
import { useOptionalPanes, useScopedPaneId } from '@/providers/panes-provider'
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
 * open tabs per pane, persisted in the graph's workspace layout so a relaunch
 * restores the session. Notes and conversations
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
  paneId,
  children,
}: {
  paneId: string
  children: ReactNode
}): ReactElement {
  const { graph } = useGraph()
  const { route, navigate } = useRouter()
  const chatSession = useOptionalChatSession()
  const panes = useOptionalPanes()
  const scopedPaneId = useScopedPaneId()
  // In a paned workspace the chrome mounts a second binding of the active
  // pane's tab model, for the palette's tab commands and the context rail.
  // That mirror reads only: the pane's own binding owns every write, so a
  // visited route is recorded once and a healing event fires once. A binding
  // with no panes at all (the note window, tests) is the only binding there
  // is and keeps doing both.
  const mirrorsActivePane = scopedPaneId === null && panes !== null
  const activeConversationId = chatSession?.activeConversationId ?? null
  const openConversation = chatSession?.openConversation

  const root = graph?.root ?? null
  const stored = useWorkspaceLayout(root)
  const updateLayout = useUpdateWorkspaceLayout()
  const pane = useMemo(() => findPane(stored, paneId) ?? undefined, [stored, paneId])
  const tabs = useMemo(() => stripOrder(pane?.tabs ?? []), [pane])

  // Every write goes through this: read this pane's own list, mutate, store
  // it back under the graph root — other panes and other graphs' sessions
  // stay untouched. Returning the same list means "no change" and writes
  // nothing. `activeKey` is passed only by the route effect, which is the one
  // place that knows which tab the pane is showing; every other write keeps
  // the stored key.
  const updateTabs = useCallback(
    (mutate: (tabs: OpenTab[]) => OpenTab[], activeKey?: string) => {
      if (root === null) {
        return
      }
      updateLayout(root, (columns) => {
        const existing = findPane(columns, paneId) ?? undefined
        const paneTabs = existing?.tabs ?? []
        const next = mutate(paneTabs)
        const nextActiveKey = activeKey ?? existing?.activeKey ?? null
        // Element-wise check: a filter that dropped nothing or a map that
        // changed nothing is a no-op, and no-op layout writes churn
        // subscribers.
        const tabsUnchanged =
          next === paneTabs ||
          (next.length === paneTabs.length && next.every((tab, index) => tab === paneTabs[index]))
        if (existing !== undefined && tabsUnchanged && nextActiveKey === existing.activeKey) {
          return columns
        }
        const updated: OpenPane = { id: paneId, tabs: next, activeKey: nextActiveKey }
        // A pane opened by the split gesture is persisted empty: its first
        // visited route is what creates the entry here when it is missing. It
        // is appended to the first column, creating one when the layout is
        // still empty (a fresh graph, before any pane has written anything).
        return existing === undefined
          ? columns.length === 0
            ? [{ id: MAIN_COLUMN_ID, panes: [updated] }]
            : columns.map((column, index) =>
                index === 0 ? { ...column, panes: [...column.panes, updated] } : column,
              )
          : columns.map((column) => ({
              ...column,
              panes: column.panes.map((entry) => (entry.id === paneId ? updated : entry)),
            }))
      })
    },
    [root, paneId, updateLayout],
  )

  const routeTab = openTabForRoute(route, activeConversationId)
  const routeTabKey = routeTab === null ? null : tabKey(routeTab)
  const activeTab =
    routeTab === null ? null : (tabs.find((tab) => tabKey(tab) === routeTabKey) ?? routeTab)
  const activePath = activeTab?.kind === 'note' ? activeTab.path : null

  // Every visited route becomes or updates one tab. Functional updates keep
  // rapid navigations and mutable singleton payloads (date/tag/query) intact.
  useEffect(() => {
    const incoming = openTabForRoute(route, activeConversationId)
    if (incoming === null || mirrorsActivePane) {
      return
    }
    updateTabs((paneTabs) => {
      const existing = paneTabs.find((tab) => tabsEqual(tab, incoming))
      if (existing === undefined) {
        return [...paneTabs, incoming]
      }
      const updated = updateOpenTabRoute(existing, incoming)
      return tabStateEqual(existing, updated)
        ? paneTabs
        : paneTabs.map((tab) => (tabsEqual(tab, incoming) ? updated : tab))
    }, tabKey(incoming))
  }, [route, activeConversationId, mirrorsActivePane, updateTabs])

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
      // Closing a split pane's last tab closes the column; the single-pane
      // workspace keeps its Daily fallback instead of emptying the window.
      const remainingCount = tabs.filter((open) => !tabsEqual(open, tab)).length
      if (remainingCount === 0 && panes !== null && panes.panes.length > 1) {
        panes.closePane(paneId)
        return
      }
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
      updateTabs((paneTabs) => {
        const remaining = paneTabs.filter((open) => !tabsEqual(open, tab))
        return remaining.length === 0 ? [createDailyTab()] : remaining
      })
    },
    [panes, paneId, activeTab, tabs, activateTab, navigate, updateTabs],
  )

  const togglePin = useCallback(
    (tab: OpenTab) => {
      updateTabs((paneTabs) =>
        paneTabs.map((open) => (tabsEqual(open, tab) ? { ...open, pinned: !open.pinned } : open)),
      )
    },
    [updateTabs],
  )

  const moveTab = useCallback(
    (tab: OpenTab, target: OpenTab) => {
      updateTabs((paneTabs) => {
        // Work in strip coordinates — that is the order the user dragged in.
        // The moved array becomes the stored order; `stripOrder` on read
        // regroups pinned-first, so both groups keep their dragged order and
        // a cross-group drop settles at the tab's own group boundary.
        const ordered = stripOrder(paneTabs)
        const from = ordered.findIndex((open) => tabsEqual(open, tab))
        const to = ordered.findIndex((open) => tabsEqual(open, target))
        if (from === -1 || to === -1 || from === to) {
          return paneTabs
        }
        const next = [...ordered]
        const [moved] = next.splice(from, 1)
        next.splice(to, 0, moved!)
        return next
      })
    },
    [updateTabs],
  )

  const pruneTab = useCallback(
    (path: string) => {
      updateTabs((paneTabs) =>
        paneTabs.filter((tab) => !(tab.kind === 'note' && tab.path === path)),
      )
    },
    [updateTabs],
  )

  useEffect(() => {
    if (mirrorsActivePane) {
      return
    }
    return onNoteMoved((from, to) => {
      updateTabs((paneTabs) => {
        const moved = paneTabs.find((tab) => tab.kind === 'note' && tab.path === from)
        const target = paneTabs.find((tab) => tab.kind === 'note' && tab.path === to)
        if (moved !== undefined && target !== undefined) {
          return paneTabs
            .filter((tab) => tab !== moved)
            .map((tab) =>
              tab === target && moved.pinned && !target.pinned ? { ...target, pinned: true } : tab,
            )
        }
        let changed = false
        const next = paneTabs.map((tab) => {
          const followed = withMovedPath(tab, from, to)
          if (followed === null) {
            return tab
          }
          changed = true
          return followed
        })
        return changed ? next : paneTabs
      })
    })
  }, [mirrorsActivePane, updateTabs])

  useEffect(() => {
    if (mirrorsActivePane) {
      return
    }
    return onChatConversationDeleted((conversationId) => {
      const deleted = tabs.find(
        (tab) => tab.kind === 'chat' && tab.conversationId === conversationId,
      )
      if (deleted !== undefined) {
        closeTab(deleted)
      }
    })
  }, [mirrorsActivePane, tabs, closeTab])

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
    if (activeTab !== null) {
      closeTab(activeTab)
    }
  }, [activeTab, closeTab])

  /** Closes `toClose`, activating `fallback` first if it removed the active tab. */
  const closeMany = useCallback(
    (toClose: OpenTab[], fallback: () => void) => {
      if (toClose.length === 0) {
        return
      }
      if (activeTab !== null && toClose.some((open) => tabsEqual(open, activeTab))) {
        fallback()
      }
      updateTabs((paneTabs) =>
        paneTabs.filter((open) => !toClose.some((closed) => tabsEqual(closed, open))),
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
    // Closing a split pane's last tab closes the column, same as `closeTab`.
    if (remaining.length === 0 && panes !== null && panes.panes.length > 1) {
      panes.closePane(paneId)
      return
    }
    if (activeTab !== null && toClose.some((open) => tabsEqual(open, activeTab))) {
      if (remaining.length > 0) {
        activateTab(remaining[0]!)
      } else {
        navigate({ kind: 'today' })
      }
    }
    updateTabs((paneTabs) => {
      const next = paneTabs.filter((open) => !toClose.some((closed) => tabsEqual(closed, open)))
      return next.length === 0 ? [createDailyTab()] : next
    })
  }, [tabs, activeTab, panes, paneId, activateTab, navigate, updateTabs])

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

import {
  createContext,
  useCallback,
  use,
  useMemo,
  useRef,
  useState,
  type ReactElement,
  type ReactNode,
} from 'react'
import { haptic } from '@/lib/haptics'
import { useSettings } from '@/providers/settings-provider'

/**
 * Side-panel visibility state, provided once per workspace so the shell
 * (which renders or hides the two sidebar rails) and the command registry
 * (`⌘\` / "Toggle sidebar", `⌘⇧\` / "Toggle context panel") share one source
 * of truth. The rails collapse independently — hide the navigation to write,
 * hide the context rail to read wide, or both for a bare sheet.
 * Session-only by design — a relaunch starts with both expanded.
 */

interface SidebarContextValue {
  /** The left (workspace) rail. */
  collapsed: boolean
  toggleSidebar: () => void
  /** The right (context) rail. */
  contextCollapsed: boolean
  /** Flips the context rail; does nothing on a route where the shell hides it. */
  toggleContextSidebar: () => void
  /**
   * The shell reports whether the current route shows the context rail at
   * all. Where it does not (Graph, Tasks, …) there is nothing to toggle, so
   * `⌘⇧\` must not flip a flag the user cannot see and find inverted on the
   * next note.
   */
  setContextRailAvailable: (available: boolean) => void
}

const SidebarContext = createContext<SidebarContextValue | null>(null)

export function SidebarProvider({ children }: { children: ReactNode }): ReactElement {
  const [collapsed, setCollapsed] = useState(false)
  const [contextCollapsed, setContextCollapsed] = useState(false)
  const toggleSidebar = useCallback(() => {
    haptic('toggle')
    setCollapsed((current) => !current)
  }, [])
  // A ref, not state: availability only gates the toggle, it never renders.
  const contextRailAvailable = useRef(true)
  const setContextRailAvailable = useCallback((available: boolean) => {
    contextRailAvailable.current = available
  }, [])
  const toggleContextSidebar = useCallback(() => {
    if (!contextRailAvailable.current) {
      return
    }
    haptic('toggle')
    setContextCollapsed((current) => !current)
  }, [])

  const value = useMemo<SidebarContextValue>(
    () => ({
      collapsed,
      toggleSidebar,
      contextCollapsed,
      toggleContextSidebar,
      setContextRailAvailable,
    }),
    [collapsed, toggleSidebar, contextCollapsed, toggleContextSidebar, setContextRailAvailable],
  )
  return <SidebarContext value={value}>{children}</SidebarContext>
}

/** Access side-panel visibility + the toggles. Use within a SidebarProvider. */
export function useSidebar(): SidebarContextValue {
  const context = use(SidebarContext)
  if (!context) {
    throw new Error('useSidebar must be used within a SidebarProvider')
  }
  return context
}

/**
 * Whether the open tabs show as the sidebar's Tabs shelf right now: the
 * "Tabs in sidebar" setting is on and the sidebar is expanded. The tabs are
 * only ever in one place, so the strip goes away entirely: its toggle and
 * arrows move to the sidebar's top row, the context rail's toggle to the
 * Details card's corner, and the pages rise into the space it held.
 * False outside the workspace (no provider: the note window, the iPhone).
 */
export function useTabsInSidebar(): boolean {
  const context = use(SidebarContext)
  const { settings } = useSettings()
  return context !== null && !context.collapsed && settings.sidebarTabs
}

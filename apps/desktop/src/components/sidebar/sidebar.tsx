import { memo, type ReactElement } from 'react'
import type { GraphInfo } from '@kore/core'
import { AudioMemoButton } from '@/components/audio-memo/audio-memo-button'
import { usePinnedNotes } from '@/hooks/use-pinned-notes'
import { useMacosTrafficLightInset } from '@/lib/use-macos-traffic-light-inset'
import { useToday } from '@/lib/use-today'
import { cn } from '@/lib/utils'
import { TRAFFIC_LIGHT_CLEARANCE } from '@/lib/window-chrome'
import type { CommandContext } from '@/lib/commands/types'
import { notePathForRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { useSidebar, useTabsInSidebar } from '@/providers/sidebar-provider'
import { AgentPresenceLayer } from '@/components/agent-presence/agent-presence-layer'
import { PanelToggle } from '@/components/panel-toggle'
import { NavigateArrows } from './navigate-arrows'
import { GraphFooter } from './graph-footer'
import { SidebarDayDrop } from './sidebar-day-drop'
import { SidebarNav } from './sidebar-nav'
import { SidebarSearch } from './sidebar-search'
import { SidebarSections } from './sidebar-sections'
import { SidebarTabs } from './sidebar-tabs'

interface SidebarProps {
  graph: GraphInfo
  /** Commands run with this — the same context the palette/shortcuts use. */
  context: CommandContext
}

/**
 * The workspace sidebar. A title-bar band holds the search field (it opens
 * the ⌘K palette) and the audio-memo mic. With "Tabs in sidebar" on, the
 * tab strip is gone, so that band holds its sidebar toggle and history
 * arrows instead and the search drops to a row of its own. Below it one row of round icons
 * (Daily, All notes, Tasks, Chat, Graph, Memory; see {@link SidebarNav}),
 * then the Pinned/Folders/Types/Tags/Library shelves (see
 * {@link SidebarSections}). Rows and shelves drag into any order or hide.
 * Past chats live in the chat's own Recent chats menu, so the sidebar has
 * one surface. The nav runs registered commands so a binding and its
 * behavior stay one definition. (Sidebar collapse stays on `Mod-\` via the registry.)
 */
export const Sidebar = memo(function Sidebar({ graph, context }: SidebarProps): ReactElement {
  const { route } = useRouter()
  const today = useToday()
  const pinned = usePinnedNotes()
  // With the setting on, the open tabs list under the nav instead of the strip.
  const tabsInSidebar = useTabsInSidebar()
  const tabsShelf = tabsInSidebar ? <SidebarTabs context={context} /> : null
  const trafficLights = useMacosTrafficLightInset()
  const currentNotePath = notePathForRoute(route, today)
  const hasActivePinnedNote =
    currentNotePath !== null && pinned.some((note) => note.path === currentNotePath)

  return (
    <div className="flex h-full min-h-0 flex-col">
      <div className="flex flex-none flex-col">
        {/* The title-bar band shares its 44px with the tab strip and the
            context rail's switcher: one optical line across the window. In a
            macOS window the traffic lights sit on that line too, so the
            search field starts just past them and shortens; fullscreen hides
            the lights and the field takes the band's left edge back. The mic
            sits at the right edge; the gap between them stays a window-drag
            region, and both sit inside window-drag-control so they stay
            clickable. */}
        <div
          data-tauri-drag-region
          className={cn(
            'flex h-11 flex-none items-center gap-1',
            // As a toolbar (tabs in the sidebar) the row's round buttons sit on
            // the nav icons' column: 12px + half a 28px button = the 26px
            // centre of the 32px nav buttons below.
            tabsInSidebar ? 'pr-3' : 'pr-2',
            trafficLights ? TRAFFIC_LIGHT_CLEARANCE.sidebarRow : tabsInSidebar ? 'pl-3' : 'pl-2.5',
          )}
        >
          {tabsInSidebar ? (
            // No tab strip: the sidebar toggle and the history arrows join the
            // lights on this line, and the search takes a row of its own.
            <SidebarStripControls />
          ) : (
            <div className="window-drag-control flex min-w-0 flex-1 items-center">
              <SidebarSearch onOpen={() => context.openPalette()} />
            </div>
          )}
          <div className="window-drag-control ml-auto flex flex-none items-center">
            <AudioMemoButton />
            {tabsInSidebar ? <ContextRailOpener /> : null}
          </div>
        </div>
        {tabsInSidebar ? (
          <>
            {/* A row, not a column: in a column the field's flex-1 collapsed
                its 32px height. Its icon sits on the nav and tab icons'
                column, and it keeps 12px to the buttons above and the nav
                below. */}
            <div className="flex px-2.5 pt-1">
              <SidebarSearch onOpen={() => context.openPalette()} />
            </div>
            <AgentPresenceLayer className="flex-wrap px-2.5 pt-2" />
          </>
        ) : null}
      </div>

      <SidebarNav context={context} route={route} hasActivePinnedNote={hasActivePinnedNote} />
      <div className="relative flex min-h-0 flex-1 flex-col">
        <SidebarDayDrop today={today} />
        <div className="mt-1 min-h-0 flex-1 overflow-y-auto pb-2">
          {tabsShelf}
          <SidebarSections />
        </div>
      </div>

      <GraphFooter graph={graph} context={context} />
    </div>
  )
})

/**
 * The way back to a closed right rail while the strip is gone ("Tabs in
 * sidebar"): open, the rail carries its own toggle in its card's corner;
 * closed, it takes no room (Mario, 2026-12-11), so the toggle waits here on
 * the toolbar row, only where the window is wide enough to show the rail.
 */
function ContextRailOpener(): ReactElement | null {
  const { contextCollapsed, toggleContextSidebar } = useSidebar()
  if (!contextCollapsed) {
    return null
  }
  return (
    <div className="hidden lg:flex">
      <PanelToggle
        side="right"
        collapsed
        onToggle={toggleContextSidebar}
        label="Toggle context panel"
      />
    </div>
  )
}

/**
 * The tab strip's left controls, on the sidebar's top row while the strip is
 * gone ("Tabs in sidebar"): the toggle that hides the sidebar and the history
 * arrows. Hiding the sidebar brings the strip, and these, back.
 */
function SidebarStripControls(): ReactElement {
  const { toggleSidebar } = useSidebar()
  return (
    <div className="window-drag-control flex flex-none items-center">
      <PanelToggle side="left" collapsed={false} onToggle={toggleSidebar} label="Toggle sidebar" />
      <NavigateArrows />
    </div>
  )
}

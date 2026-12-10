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
import { useTabsInSidebar } from '@/providers/sidebar-provider'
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
 * the ⌘K palette) and the audio-memo mic; below it one row of round icons
 * (Daily, All notes, Tasks, Chat, Graph, Memory; see {@link SidebarNav}),
 * then the Pinned/Folders/Types/Tags/Library shelves (see
 * {@link SidebarSections}). Rows and shelves drag into any order or hide.
 * Past chats live in the chat's own Recent chats menu, so the sidebar has
 * one surface. The nav runs registered commands so a binding and its
 * behavior stay one definition. The terminal opens as a tab from the tab
 * strip's "+" menu. (Sidebar collapse stays on `Mod-\` via the registry.)
 */
export const Sidebar = memo(function Sidebar({ graph, context }: SidebarProps): ReactElement {
  const { route } = useRouter()
  const today = useToday()
  const pinned = usePinnedNotes()
  // With the setting on, the open tabs list under the nav instead of the strip.
  const tabsShelf = useTabsInSidebar() ? <SidebarTabs context={context} /> : null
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
            'flex h-11 flex-none items-center gap-1 pr-2',
            trafficLights ? TRAFFIC_LIGHT_CLEARANCE.sidebarRow : 'pl-2.5',
          )}
        >
          <div className="window-drag-control flex min-w-0 flex-1 items-center">
            <SidebarSearch onOpen={() => context.openPalette()} />
          </div>
          <div className="window-drag-control flex flex-none items-center">
            <AudioMemoButton />
          </div>
        </div>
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

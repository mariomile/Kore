import { memo, type ReactElement } from 'react'
import { WorkspaceTabsStrip } from '@/components/note-tabs-strip'
import { PaneCard } from '@/components/pane-card'
import { BeneathSettings } from '@/components/settings-modal'
import { SplitTabView } from '@/components/split-tab-view'
import type { CommandContext } from '@/lib/commands/types'
import { cn } from '@/lib/utils'
import { FocusedDailyArrivalReset, FocusedDailyProvider } from '@/providers/focused-daily-provider'
import { NoteFindProvider } from '@/providers/note-find-provider'
import { OpenTabsProvider } from '@/providers/open-tabs-provider'
import { MAIN_PANE_ID, PaneScope, usePanes } from '@/providers/panes-provider'
import { useTabsInSidebar } from '@/providers/sidebar-provider'
import { RouterProvider } from '@/routing/router'

interface WorkspacePaneProps {
  commandContext: CommandContext
  /** The rail toggles belong to one strip only. */
  showSidebarToggle: boolean
  showContextToggle: boolean
}

/**
 * The workspace's content column: the tab strip (unless the tabs live in the
 * sidebar) over the active tab. A page tab shows in the main pane's card; a
 * split tab draws its panes there instead, while the main pane's card stays
 * mounted out of sight so its warm notes are there when a page tab comes
 * back. The main pane owns the window's tab list: it records every page it
 * arrives at as a tab.
 */
export const WorkspacePane = memo(function WorkspacePane({
  commandContext,
  showSidebarToggle,
  showContextToggle,
}: WorkspacePaneProps): ReactElement {
  const { main, split, zoomed } = usePanes()
  // With the tabs in the sidebar there is no strip: the card rises to the
  // window's top, leaving the overlaid title-bar strip only its 8px gutter.
  const stripless = useTabsInSidebar()

  return (
    <PaneScope id={MAIN_PANE_ID}>
      <RouterProvider store={main.router}>
        <BeneathSettings>
          <FocusedDailyProvider store={main.focusedDaily}>
            {/* The focused day is this pane's: only the pane that owns the
            router and the store may reset it on arrival. */}
            <FocusedDailyArrivalReset />
            <OpenTabsProvider>
              <NoteFindProvider>
                <div
                  data-testid="workspace-pane"
                  className="workspace-main flex min-h-[200px] min-w-[360px] flex-1 flex-col"
                >
                  <WorkspaceTabsStrip
                    commandContext={commandContext}
                    showSidebarToggle={showSidebarToggle}
                    showContextToggle={showContextToggle}
                  />
                  <div
                    data-testid="note-pane-gutter"
                    className={cn(
                      'workspace-pane-gutter min-h-0 flex-1 pl-2 pb-2',
                      stripless && 'pt-2',
                    )}
                  >
                    <div className={split === null ? 'h-full' : 'hidden'}>
                      <PaneCard
                        paneId={MAIN_PANE_ID}
                        active={split === null}
                        nearestRail={showContextToggle}
                        offscreen={split !== null}
                      />
                    </div>
                    {split === null ? null : (
                      <SplitTabView split={split} zoomed={zoomed} railBeside={showContextToggle} />
                    )}
                  </div>
                </div>
              </NoteFindProvider>
            </OpenTabsProvider>
          </FocusedDailyProvider>
        </BeneathSettings>
      </RouterProvider>
    </PaneScope>
  )
})

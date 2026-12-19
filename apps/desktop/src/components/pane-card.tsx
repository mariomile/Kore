import type { ReactElement } from 'react'
import { AppShell } from '@/components/app-shell'
import { NoteFindBar } from '@/components/note-find-bar'
import { PaneCornerControls, usePaneCorner } from '@/components/pane-corner-controls'
import { PaneDropZones } from '@/components/pane-drop-zones'
import { RouteContent } from '@/components/route-content'
import { cn } from '@/lib/utils'
import { useTabsInSidebar } from '@/providers/sidebar-provider'

interface PaneCardProps {
  paneId: string
  active: boolean
  /** The pane beside the context rail carries its opener while the rail is closed. */
  nearestRail: boolean
  /** Mounted out of sight (the main pane behind a split): it takes no drops. */
  offscreen?: boolean
}

/** One pane's floating card: its corner controls over the routed page. */
export function PaneCard({
  paneId,
  active,
  nearestRail,
  offscreen = false,
}: PaneCardProps): ReactElement {
  const stripless = useTabsInSidebar()
  const corner = usePaneCorner(paneId, nearestRail)
  return (
    <div
      className={cn(
        // A query container, so a page can lay its chrome out for a narrow
        // split pane.
        'app-glass-card @container/pane relative h-full overflow-hidden rounded-xl bg-surface',
        !active && 'opacity-95',
        // The card reaches into the overlaid title-bar strip: it lifts above
        // it so its top stays clickable.
        stripless && 'window-drag-control',
        corner.clearClass,
      )}
    >
      <PaneCornerControls paneId={paneId} corner={corner} />
      <AppShell className="bg-transparent">
        <div className="relative flex h-full flex-col">
          <div className="min-h-0 flex-1">
            <RouteContent />
          </div>

          <NoteFindBar />
          {/* Only mounted while a page is in flight, so nothing sits between
          the pointer and the editor otherwise. */}
          {offscreen ? null : <PaneDropZones nodeId={paneId} />}
        </div>
      </AppShell>
    </div>
  )
}

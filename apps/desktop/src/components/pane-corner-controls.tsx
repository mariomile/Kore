import type { ReactElement } from 'react'
import { Close } from '@/components/icons'
import { PanelToggle } from '@/components/panel-toggle'
import { usePanes } from '@/providers/panes-provider'
import { useSidebar, useTabsInSidebar } from '@/providers/sidebar-provider'

export interface PaneCorner {
  /** More than one pane: this one can close. */
  closable: boolean
  /** The pane beside the context rail, while the rail is closed. */
  railOpener: boolean
  /**
   * Sets `--pane-corner-clear` on the card: how far a page's own top-right
   * chrome steps left (`clear-pane-corner`) so the corner buttons never
   * cover it. The rail opener only shows where the rail can (`lg`).
   */
  clearClass: string | undefined
}

/**
 * What a pane's tab strip carried for the pane itself, while "Tabs in
 * sidebar" leaves no strip (Mario, 2026-12-12: "non ho modo di chiudere i
 * tab in split", "non ho modo di aprire la right sidebar della nota"). With
 * the strip, it is all off.
 */
export function usePaneCorner(nearestRail: boolean): PaneCorner {
  const stripless = useTabsInSidebar()
  const { panes } = usePanes()
  const { contextCollapsed } = useSidebar()
  const closable = stripless && panes.length > 1
  const railOpener = stripless && nearestRail && contextCollapsed
  let clearClass: string | undefined
  if (closable && railOpener) {
    clearClass = '[--pane-corner-clear:2.25rem] lg:[--pane-corner-clear:4.125rem]'
  } else if (closable) {
    clearClass = '[--pane-corner-clear:2.25rem]'
  } else if (railOpener) {
    clearClass = 'lg:[--pane-corner-clear:2.25rem]'
  }
  return { closable, railOpener, clearClass }
}

interface PaneCornerControlsProps {
  paneId: string
  corner: PaneCorner
}

/**
 * The pane's own round buttons in its card's top right corner: open the
 * context rail (on the pane beside it, while it is closed; open, the rail
 * keeps its toggle in its own card's corner, so the two read as one control)
 * and close the split.
 */
export function PaneCornerControls({
  paneId,
  corner,
}: PaneCornerControlsProps): ReactElement | null {
  const { closePane } = usePanes()
  const { toggleContextSidebar } = useSidebar()
  if (!corner.closable && !corner.railOpener) {
    return null
  }
  return (
    <div
      data-testid="pane-corner-controls"
      className="absolute top-3.5 right-3 z-20 flex items-center gap-0.5"
    >
      {corner.railOpener ? (
        <div className="hidden lg:flex">
          <PanelToggle
            side="right"
            collapsed
            onToggle={toggleContextSidebar}
            label="Toggle context panel"
          />
        </div>
      ) : null}
      {corner.closable ? (
        <button
          type="button"
          aria-label="Close pane"
          title="Close pane"
          onClick={() => {
            closePane(paneId)
          }}
          className="app-icon-button text-text-muted hover:text-text"
        >
          <Close aria-hidden className="size-3.5" />
        </button>
      ) : null}
    </div>
  )
}

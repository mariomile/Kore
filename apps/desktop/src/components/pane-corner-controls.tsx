import { useState, type ReactElement } from 'react'
import { Close, Maximize, PopOut, SplitDown, SplitRight, SwapHorizontal } from '@/components/icons'
import { PanelToggle } from '@/components/panel-toggle'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuShortcut,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import { formatBindingLabel } from '@/lib/keybindings'
import { cn } from '@/lib/utils'
import { MAIN_PANE_ID, usePanes } from '@/providers/panes-provider'
import { useSidebar, useTabsInSidebar } from '@/providers/sidebar-provider'

export interface PaneCorner {
  /** The split button: every pane has one, so any page can split. */
  splitMenu: boolean
  /** A pane of a split: it can close on its own. */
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
 * Literal classes per button count (Tailwind only builds classes it can read
 * in the source): one round button clears 2.25rem, each more 1.875rem.
 */
const CLEAR_CLASS = {
  one: '[--pane-corner-clear:2.25rem]',
  two: '[--pane-corner-clear:4.125rem]',
  oneThenTwo: '[--pane-corner-clear:2.25rem] lg:[--pane-corner-clear:4.125rem]',
  twoThenThree: '[--pane-corner-clear:4.125rem] lg:[--pane-corner-clear:6rem]',
} as const

/**
 * What a pane carries for itself in its card's corner: the split button, a
 * close button in a split, and the context rail opener while "Tabs in
 * sidebar" leaves no strip to hold it (Mario, 2026-12-12: "non ho modo di
 * aprire la right sidebar della nota"). With the strip on, the strip keeps
 * the rail toggle and the corner keeps the split controls.
 */
export function usePaneCorner(paneId: string, nearestRail: boolean): PaneCorner {
  const stripless = useTabsInSidebar()
  const { contextCollapsed } = useSidebar()
  const closable = paneId !== MAIN_PANE_ID
  const railOpener = stripless && nearestRail && contextCollapsed
  const clearClass = closable
    ? railOpener
      ? CLEAR_CLASS.twoThenThree
      : CLEAR_CLASS.two
    : railOpener
      ? CLEAR_CLASS.oneThenTwo
      : CLEAR_CLASS.one
  return { splitMenu: true, closable, railOpener, clearClass }
}

interface PaneCornerControlsProps {
  paneId: string
  corner: PaneCorner
}

const SPLIT_RIGHT = 'Alt-Mod-\\'
const SPLIT_DOWN = 'Alt-Mod-Shift-\\'
const ZOOM = 'Alt-Mod-enter'
const CLOSE = 'Mod-w'

/**
 * The pane's own round buttons in its card's top right corner: open the
 * context rail (on the pane beside it, while it is closed), the split menu,
 * and close the pane when it is one of a split's.
 */
export function PaneCornerControls({ paneId, corner }: PaneCornerControlsProps): ReactElement {
  const panes = usePanes()
  const { toggleContextSidebar } = useSidebar()
  const [menuOpen, setMenuOpen] = useState(false)
  const inSplit = paneId !== MAIN_PANE_ID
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
      <DropdownMenu open={menuOpen} onOpenChange={setMenuOpen}>
        <DropdownMenuTrigger
          aria-label="Split"
          title="Split"
          className={cn('app-icon-button text-text-muted hover:text-text', menuOpen && 'text-text')}
        >
          <SplitRight aria-hidden className="size-3.5" />
        </DropdownMenuTrigger>
        <DropdownMenuContent align="end" className="min-w-60">
          <DropdownMenuItem
            onClick={() => {
              panes.splitPane(paneId, 'right')
            }}
          >
            <SplitRight aria-hidden />
            Split right
            <DropdownMenuShortcut>{formatBindingLabel(SPLIT_RIGHT)}</DropdownMenuShortcut>
          </DropdownMenuItem>
          <DropdownMenuItem
            onClick={() => {
              panes.splitPane(paneId, 'bottom')
            }}
          >
            <SplitDown aria-hidden />
            Split down
            <DropdownMenuShortcut>{formatBindingLabel(SPLIT_DOWN)}</DropdownMenuShortcut>
          </DropdownMenuItem>
          {inSplit ? (
            <>
              <DropdownMenuSeparator />
              <DropdownMenuItem
                onClick={() => {
                  panes.toggleZoom(paneId)
                }}
              >
                <Maximize aria-hidden />
                {panes.zoomed === paneId ? 'Show all panes' : 'Zoom this pane'}
                <DropdownMenuShortcut>{formatBindingLabel(ZOOM)}</DropdownMenuShortcut>
              </DropdownMenuItem>
              <DropdownMenuItem
                disabled={panes.zoomed !== null}
                onClick={() => {
                  panes.swapPane(paneId)
                }}
              >
                <SwapHorizontal aria-hidden />
                Swap with the pane beside
              </DropdownMenuItem>
              <DropdownMenuItem
                onClick={() => {
                  panes.movePaneToTab(paneId)
                }}
              >
                <PopOut aria-hidden />
                Move to its own tab
              </DropdownMenuItem>
              <DropdownMenuSeparator />
              <DropdownMenuItem
                onClick={() => {
                  panes.closePane(paneId)
                }}
              >
                <Close aria-hidden />
                Close pane
                <DropdownMenuShortcut>{formatBindingLabel(CLOSE)}</DropdownMenuShortcut>
              </DropdownMenuItem>
            </>
          ) : null}
        </DropdownMenuContent>
      </DropdownMenu>
      {corner.closable ? (
        <button
          type="button"
          aria-label="Close pane"
          title="Close pane"
          onClick={() => {
            panes.closePane(paneId)
          }}
          className="app-icon-button text-text-muted hover:text-text"
        >
          <Close aria-hidden className="size-3.5" />
        </button>
      ) : null}
    </div>
  )
}

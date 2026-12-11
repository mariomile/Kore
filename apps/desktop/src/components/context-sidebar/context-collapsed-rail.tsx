import type { ReactElement } from 'react'
import { PanelRight } from '@/components/icons'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { keybindingFor } from '@/lib/commands/app-commands'
import { useSidebar } from '@/providers/sidebar-provider'

const TOGGLE_CONTEXT_BINDING = keybindingFor('contextSidebar.toggle')

/**
 * The collapsed right rail: its top band holds the toggle that brings the
 * page's details back. The rail has one panel, so there is nothing else to
 * pick here, and nothing heavy stays mounted while it is closed.
 */
export function ContextCollapsedRail(): ReactElement {
  const { toggleContextSidebar } = useSidebar()
  return (
    <div className="flex h-full min-h-0 w-full flex-col items-center">
      <div
        data-tauri-drag-region
        className="flex h-11 w-full flex-none items-center justify-center"
      >
        <div className="window-drag-control flex items-center justify-center">
          <Tooltip>
            <TooltipTrigger
              render={
                <button
                  type="button"
                  aria-label="Toggle context panel"
                  aria-pressed={false}
                  onClick={toggleContextSidebar}
                  className="flex size-8 items-center justify-center rounded-lg text-text-muted transition-colors duration-100 hover:bg-surface-hover hover:text-text focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
                >
                  <PanelRight aria-hidden className="size-4" />
                </button>
              }
            />
            <TooltipContent side="left">
              Show details{' '}
              {TOGGLE_CONTEXT_BINDING !== null ? (
                <ShortcutKeys binding={TOGGLE_CONTEXT_BINDING} />
              ) : null}
            </TooltipContent>
          </Tooltip>
        </div>
      </div>
    </div>
  )
}

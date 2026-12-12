import type { ReactElement } from 'react'
import { PanelLeft, PanelRight } from '@/components/icons'
import { cn } from '@/lib/utils'

interface PanelToggleProps {
  side: 'left' | 'right'
  collapsed: boolean
  onToggle: () => void
  label: string
}

/**
 * A rail's show/hide toggle: panel-left for the sidebar, panel-right for the
 * context rail. They bookend the tab strip; with the tabs in the sidebar the
 * left one sits on the sidebar's top row and the right one in the Details
 * card's corner (closed, in the corner of the pane beside it). `aria-pressed` reports the rail's visibility (pressed =
 * shown), and the icon dims while its rail is hidden so the chrome itself
 * tells the layout state at a glance.
 */
export function PanelToggle({ side, collapsed, onToggle, label }: PanelToggleProps): ReactElement {
  const Icon = side === 'left' ? PanelLeft : PanelRight
  return (
    <button
      type="button"
      aria-label={label}
      title={label}
      aria-pressed={!collapsed}
      onClick={onToggle}
      className={cn(
        'app-icon-button hover:text-text',
        collapsed ? 'text-text-muted' : 'text-text-secondary',
      )}
    >
      <Icon aria-hidden className="size-3.5" />
    </button>
  )
}

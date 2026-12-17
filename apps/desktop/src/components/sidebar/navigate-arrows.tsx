import type { ComponentType, ReactElement } from 'react'
import { ChevronLeft, ChevronRight } from '@/components/icons'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { HistoryMenu } from '@/components/sidebar/history-menu'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { keybindingFor } from '@/lib/commands/app-commands'
import { useRouter } from '@/routing/router'

const BACK_BINDING = keybindingFor('history.back')
const FORWARD_BINDING = keybindingFor('history.forward')

const BUTTON_CLASS =
  'app-icon-button text-text-muted hover:text-text ' +
  'disabled:opacity-50 disabled:hover:text-text-muted'

/**
 * The sidebar's back/forward history arrows (the original app's
 * `NavigateArrows`): ghost chevron buttons over the router's history stack,
 * disabled at either end of it. A right-click lists the pages that way.
 */
export function NavigateArrows(): ReactElement {
  const { back, forward, canBack, canForward } = useRouter()

  return (
    // The arrows sit inside the overlaid macOS title-bar band, where the
    // WindowDragRegion strip would otherwise swallow their clicks into a
    // window drag; window-drag-control keeps them above it without outranking
    // same-z overlays mounted later, such as the command palette.
    <div className="window-drag-control flex items-center">
      <Arrow
        direction="back"
        label="Go back"
        icon={ChevronLeft}
        binding={BACK_BINDING}
        disabled={!canBack}
        onClick={back}
      />
      <Arrow
        direction="forward"
        label="Go forward"
        icon={ChevronRight}
        binding={FORWARD_BINDING}
        disabled={!canForward}
        onClick={forward}
      />
    </div>
  )
}

function Arrow({
  direction,
  label,
  icon: Icon,
  binding,
  disabled,
  onClick,
}: {
  direction: 'back' | 'forward'
  label: string
  icon: ComponentType<{ 'aria-hidden'?: boolean; className?: string }>
  binding: ReturnType<typeof keybindingFor>
  disabled: boolean
  onClick: () => void
}): ReactElement {
  return (
    <HistoryMenu direction={direction}>
      <span className="flex">
        <Tooltip>
          {/* Span wrapper keeps pointer events alive when the button is disabled,
              so the tooltip still opens at the start of the history stack. */}
          <TooltipTrigger
            render={
              <span>
                <button
                  type="button"
                  aria-label={label}
                  disabled={disabled}
                  onClick={onClick}
                  className={BUTTON_CLASS}
                >
                  <Icon aria-hidden className="size-4" />
                </button>
              </span>
            }
          />
          <TooltipContent>
            {label} {binding && <ShortcutKeys binding={binding} />}
          </TooltipContent>
        </Tooltip>
      </span>
    </HistoryMenu>
  )
}

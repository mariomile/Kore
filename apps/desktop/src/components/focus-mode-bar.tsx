import { useEffect, useState, type ReactElement } from 'react'
import { Close } from '@/components/icons'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { keybindingFor } from '@/lib/commands/app-commands'
import { formatBindingLabel } from '@/lib/keybindings'
import { setFocusMode, useFocusMode } from '@/lib/focus-mode'
import { cn } from '@/lib/utils'

const FOCUS_MODE_BINDING = keybindingFor('view.focusMode')

interface FocusModeBarProps {
  /** Mac: a pill at the bottom centre. iPhone: top right, under the safe area. */
  placement: 'bottom' | 'top'
}

/**
 * The only chrome focus mode keeps: the note's word count and a way out. It
 * fades away while you type and comes back when the pointer moves (Mac) or
 * stays put (iPhone, where there is no pointer to bring it back).
 */
export function FocusModeBar({ placement }: FocusModeBarProps): ReactElement | null {
  const { active, words } = useFocusMode()
  const [typing, setTyping] = useState(false)

  useEffect(() => {
    if (!active || placement === 'top') return
    const onKey = (): void => setTyping(true)
    const onMove = (): void => setTyping(false)
    window.addEventListener('keydown', onKey)
    window.addEventListener('pointermove', onMove)
    return () => {
      window.removeEventListener('keydown', onKey)
      window.removeEventListener('pointermove', onMove)
    }
  }, [active, placement])

  if (!active) return null

  const touch = placement === 'top'
  return (
    <div
      role="toolbar"
      aria-label="Focus mode"
      className={cn(
        'kore-focus-bar fixed z-50 flex items-center gap-1 rounded-full bg-surface/90 p-1 text-text-muted shadow-lg ring-1 ring-border backdrop-blur transition-opacity duration-300 ease-swift motion-reduce:transition-none',
        touch
          ? 'top-[calc(env(safe-area-inset-top)+0.5rem)] right-[max(env(safe-area-inset-right),1rem)]'
          : 'bottom-5 left-1/2 -translate-x-1/2',
        typing && 'pointer-events-none opacity-0',
      )}
    >
      <span className={cn('px-2.5 tabular-nums', touch ? 'text-sm' : 'text-xs')} aria-live="polite">
        {words === null ? 'Focus' : `${words.toLocaleString()} ${words === 1 ? 'word' : 'words'}`}
      </span>
      <Tooltip>
        <TooltipTrigger
          render={
            <button
              type="button"
              aria-label="Exit focus mode"
              onClick={() => setFocusMode(false)}
              className={cn(
                'flex items-center justify-center rounded-full transition-colors duration-150 ease-swift hover:bg-surface-hover hover:text-text active:bg-surface-active',
                touch ? 'size-11' : 'size-7',
              )}
            />
          }
        >
          <Close aria-hidden className={touch ? 'size-4' : 'size-3.5'} />
        </TooltipTrigger>
        <TooltipContent side="top">
          Exit focus
          {FOCUS_MODE_BINDING === null ? '' : ` ${formatBindingLabel(FOCUS_MODE_BINDING)}`}
        </TooltipContent>
      </Tooltip>
    </div>
  )
}

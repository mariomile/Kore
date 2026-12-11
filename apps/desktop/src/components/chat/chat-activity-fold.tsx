import { useState, type ReactElement, type ReactNode } from 'react'
import { ChevronDown, ChevronRight } from '@/components/icons'
import { Spinner } from '@/components/ui/spinner'
import type { ChatTurn } from '@kore/core'
import { cn } from '@/lib/utils'

interface ChatActivityFoldProps {
  /** How many steps the fold holds. */
  count: number
  /** How many of them failed; shown, quietly, once the run settles. */
  failed: number
  /** Whether a step is still running; the header reads "Working" while the turn streams. */
  working: boolean
  /** The running step, shown beside "Working" when there is one to name. */
  liveLabel: string | null
  turnStatus: ChatTurn['status']
  /** The list's accessible name. */
  label: string
  children: ReactNode
}

/**
 * A run of agent activity folded into one line: "Working" with the live
 * step while the turn streams, "Worked · N steps" once it settles. Open
 * while the turn streams so the user watches the agent work, folded once it
 * is done; a click overrides either way. Both the app's own tool chips and
 * a CLI engine's steps fold through it, so they read the same.
 */
export function ChatActivityFold({
  count,
  failed,
  working: running,
  liveLabel,
  turnStatus,
  label,
  children,
}: ChatActivityFoldProps): ReactElement {
  const [toggled, setToggled] = useState<boolean | null>(null)
  const streaming = turnStatus === 'streaming'
  const open = toggled ?? streaming
  const working = streaming && running
  const Chevron = open ? ChevronDown : ChevronRight

  return (
    <div className="flex max-w-full min-w-0 flex-col gap-1.5">
      <button
        type="button"
        aria-expanded={open}
        onClick={() => setToggled(!open)}
        className="kore-chat-activity flex min-w-0 items-center gap-1.5 self-start rounded-md text-xs text-text-muted hover:text-text"
      >
        {working ? <Spinner className="size-3.5 shrink-0" /> : null}
        <span className={cn('shrink-0', working && 'kore-chat-shimmer')}>
          {working ? 'Working' : `Worked · ${count} ${count === 1 ? 'step' : 'steps'}`}
        </span>
        {working && liveLabel !== null ? (
          <span className="min-w-0 truncate">{liveLabel}</span>
        ) : !working && failed > 0 ? (
          <span className="shrink-0">· {failed} didn’t work</span>
        ) : null}
        <Chevron aria-hidden className="size-3.5 shrink-0" />
      </button>
      {open ? (
        <ul className="flex min-w-0 flex-col gap-1 pl-1" aria-label={label}>
          {children}
        </ul>
      ) : null}
    </div>
  )
}

/** A failed step's error, opened on demand: muted, wrapped, selectable. */
export function ChatErrorDetail({
  error,
  className,
}: {
  error: string
  className?: string
}): ReactElement {
  return (
    <p
      className={cn(
        'rounded-lg bg-surface-hover px-2.5 py-1.5 font-mono text-xs break-words whitespace-pre-wrap text-text-muted select-text',
        className,
      )}
    >
      {error}
    </p>
  )
}

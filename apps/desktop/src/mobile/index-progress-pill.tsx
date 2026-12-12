import type { ReactElement } from 'react'
import { firstIndexProgressLabel, useFirstIndexProgress } from '@/lib/use-first-index-progress'
import { useKeyboardVisible } from '@/mobile/use-keyboard'

/**
 * Progress for the first index of a vault, in the sync pill's shape (see
 * {@link useFirstIndexProgress} for when it shows). A silent shell reads as
 * frozen while every note is read; the pill says what is happening and how
 * far it is.
 */
export function IndexProgressPill(): ReactElement | null {
  const progress = useFirstIndexProgress()
  const keyboardVisible = useKeyboardVisible()

  if (progress === null || keyboardVisible) {
    return null
  }

  return (
    <div
      role="status"
      className="flex items-center gap-1.5 rounded-full border border-border bg-surface px-3 py-1 text-xs font-medium tabular-nums shadow-sm"
    >
      <span aria-hidden className="size-1.5 rounded-full bg-accent motion-safe:animate-pulse" />
      {firstIndexProgressLabel(progress)}
    </div>
  )
}

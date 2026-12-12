import type { ReactElement } from 'react'
import { Progress, ProgressLabel } from '@/components/ui/progress'
import { firstIndexProgressLabel, useFirstIndexProgress } from '@/lib/use-first-index-progress'

/**
 * The sidebar's status above the vault row while a first index reads the
 * vault: lists and search are still filling, and this says so and how far it
 * is, in the iPhone pill's words. Gone the moment the vault is read. A leaf
 * of its own, so the ticking count re-renders these two lines and not the
 * sidebar.
 */
export function FirstIndexStatus(): ReactElement | null {
  const progress = useFirstIndexProgress()
  if (progress === null) {
    return null
  }
  return (
    <Progress
      value={progress.done}
      max={progress.total}
      // On the section titles' line: flush with "Folders" above and the
      // vault's swatch below. A hairline track, quieter than a settings bar.
      // The fill steps with each tick instead of easing between them: an
      // eased width re-lays out every frame, for the whole read, on the
      // thread the read needs.
      className="flex-none gap-1.5 px-5 pt-2 [&_[data-slot=progress-indicator]]:transition-none [&_[data-slot=progress-track]]:h-1"
    >
      <ProgressLabel className="text-2xs font-normal tabular-nums text-text-muted">
        {firstIndexProgressLabel(progress)}
      </ProgressLabel>
    </Progress>
  )
}

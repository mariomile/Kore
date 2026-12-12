import type { ReactElement } from 'react'
import { ChevronLeft } from '@/components/icons'
import { Button } from '@/components/ui/button'

/**
 * The round Back button of an iPhone header bar. It is pulled 6px out of the
 * bar's 16px gutter, and every bar that has one (the pushed-screen header,
 * All notes, a folder, a type) renders this, so Back sits in one place from
 * one screen of the stack to the next.
 */
export function MobileBackButton({ onBack }: { onBack: () => void }): ReactElement {
  return (
    <Button
      variant="ghost"
      size="icon"
      className="-ml-1.5 size-11 shrink-0 rounded-full bg-surface-hover"
      aria-label="Back"
      onClick={onBack}
    >
      <ChevronLeft />
    </Button>
  )
}

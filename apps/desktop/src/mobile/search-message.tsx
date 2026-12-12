import type { ReactElement } from 'react'
import { SearchOff } from '@/components/icons'
import { firstIndexProgressLabel, useFirstIndexProgress } from '@/lib/use-first-index-progress'
import { useKeyboardVisible } from '@/mobile/use-keyboard'

interface SearchMessageProps {
  icon: ReactElement
  text: string
  /** A quieter second line under the text. */
  detail?: string | null
}

/** A search surface's centered message: nothing here, nothing matching, or a failed search. */
export function SearchMessage({ icon, text, detail = null }: SearchMessageProps): ReactElement {
  return (
    <div
      className="flex flex-1 flex-col items-center justify-center gap-2 text-text-muted"
      style={{ paddingTop: 'var(--mobile-header-height, 0px)' }}
    >
      {icon}
      <div className="flex flex-col items-center gap-0.5">
        <p className="text-sm">{text}</p>
        {detail !== null ? <p className="text-xs tabular-nums">{detail}</p> : null}
      </div>
    </div>
  )
}

/**
 * The message of a search that found nothing. While a first index is still
 * reading the vault that only means "not read yet", so it says "yet". How
 * far the read is belongs to the status pill; the keyboard hides the pill,
 * so while it is up the count moves here and is on screen exactly once.
 */
export function NoMatches(): ReactElement {
  const progress = useFirstIndexProgress()
  const keyboardVisible = useKeyboardVisible()
  return (
    <SearchMessage
      icon={<SearchOff className="size-6" />}
      text={progress === null ? 'No matches' : 'No matches yet'}
      detail={progress !== null && keyboardVisible ? firstIndexProgressLabel(progress) : null}
    />
  )
}

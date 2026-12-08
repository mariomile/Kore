import type { ReactElement } from 'react'
import { ArrowDown, ArrowUp } from '@/components/icons'

interface BacklinkSortArrowProps {
  /** The active backlinks sort runs ascending (arrow up) or descending (down). */
  ascending: boolean
  className?: string
}

/** The direction arrow on the active row of the backlinks sort menu (Mac and iPhone). */
export function BacklinkSortArrow({ ascending, className }: BacklinkSortArrowProps): ReactElement {
  const Arrow = ascending ? ArrowUp : ArrowDown
  return <Arrow aria-label={ascending ? 'Ascending' : 'Descending'} className={className} />
}

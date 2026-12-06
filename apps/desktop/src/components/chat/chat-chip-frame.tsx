import type { ReactElement, ReactNode } from 'react'
import { Marker, MarkerContent, MarkerIcon } from '@/components/ui/marker'
import { Spinner } from '@/components/ui/spinner'

export interface ChipFrameProps {
  pending: boolean
  icon: ReactElement
  children: ReactNode
  /** When true, the label can wrap so an action button isn't clipped. */
  wrap?: boolean | undefined
}

/** The shared marker shell: a spinner while pending, the tool's icon after. */
export function ChipFrame({ pending, icon, children, wrap = false }: ChipFrameProps): ReactElement {
  return (
    <Marker className="text-xs text-text-muted">
      <MarkerIcon>{pending ? <Spinner /> : icon}</MarkerIcon>
      <MarkerContent className={wrap ? 'flex flex-wrap items-center gap-1' : 'truncate'}>
        {children}
      </MarkerContent>
    </Marker>
  )
}

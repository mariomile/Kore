import type { ReactElement, ReactNode } from 'react'
import { Marker, MarkerContent, MarkerIcon } from '@/components/ui/marker'
import { Spinner } from '@/components/ui/spinner'
import { cn } from '@/lib/utils'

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
    <Marker className="kore-chat-activity text-xs text-text-muted">
      <MarkerIcon>{pending ? <Spinner /> : icon}</MarkerIcon>
      <MarkerContent
        className={cn(
          wrap ? 'flex flex-wrap items-center gap-1' : 'truncate',
          pending && 'kore-chat-shimmer',
        )}
      >
        {children}
      </MarkerContent>
    </Marker>
  )
}

import type { ReactElement, ReactNode } from 'react'
import { cn } from '@/lib/utils'

interface InlineRowProps {
  label: string
  description: string
  children: ReactNode
  className?: string
}

/** A label and its help text on the left, one control pinned right. */
export function InlineRow({
  label,
  description,
  children,
  className,
}: InlineRowProps): ReactElement {
  return (
    <div className={cn('flex items-center justify-between gap-6', className)}>
      <div className="min-w-0">
        <div className="text-sm font-medium text-text">{label}</div>
        <p className="mt-0.5 text-xs text-text-muted">{description}</p>
      </div>
      {children}
    </div>
  )
}

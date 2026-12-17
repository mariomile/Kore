import type { ReactElement } from 'react'
import type { OpenTab } from '@kore/core'
import { OpenTabIcon } from '@/components/open-tab-icon'
import { useTabTitles } from '@/hooks/use-open-tab-items'

/**
 * The page in flight while a tab is dragged: a floating pill with its mark
 * and title, so the pointer carries something you can read over any card.
 */
export function DraggedTabGhost({ tab }: { tab: OpenTab }): ReactElement {
  const [item] = useTabTitles([tab])
  return (
    <div className="flex h-8 w-max max-w-64 cursor-grabbing items-center gap-2 rounded-full bg-surface px-3.5 text-[13px] font-medium text-text shadow-lg">
      <OpenTabIcon tab={tab} className="size-3.5 shrink-0" />
      <span className="min-w-0 truncate">{item?.title ?? ''}</span>
    </div>
  )
}

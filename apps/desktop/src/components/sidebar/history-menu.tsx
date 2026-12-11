import { useMemo, type ReactElement, type ReactNode } from 'react'
import { displayNoteTitle, type DateFormat } from '@kore/core'
import { OpenTabIcon } from '@/components/open-tab-icon'
import {
  ContextMenu,
  ContextMenuContent,
  ContextMenuItem,
  ContextMenuTrigger,
} from '@/components/ui/context-menu'
import { useTabTitles } from '@/hooks/use-open-tab-items'
import { formatWeekdayShortDate, parseIsoDate } from '@/lib/dates'
import { openTabForRoute } from '@/providers/open-tab'
import { useSettings } from '@/providers/settings-provider'
import type { Route } from '@/routing/route'
import { useRouter } from '@/routing/router'

/** The most pages one menu lists. */
const MAX_STEPS = 12

/**
 * Right-click on the back (or forward) arrow: the pages that way, nearest
 * first, the way Safari's arrows list them. Picking one jumps straight
 * there. With nothing that way the arrow is left as it is.
 */
export function HistoryMenu({
  direction,
  children,
}: {
  direction: 'back' | 'forward'
  children: ReactElement
}): ReactNode {
  const { history, historyIndex } = useRouter()
  const empty = direction === 'back' ? historyIndex === 0 : historyIndex >= history.length - 1
  if (empty) {
    return children
  }
  return (
    <ContextMenu>
      <ContextMenuTrigger render={children} />
      <ContextMenuContent className="max-w-72">
        <HistorySteps direction={direction} />
      </ContextMenuContent>
    </ContextMenu>
  )
}

/** Mounted only while the menu is open, so titles are read only then. */
function HistorySteps({ direction }: { direction: 'back' | 'forward' }): ReactElement {
  const { history, historyIndex, go } = useRouter()
  const { settings } = useSettings()
  const steps = useMemo(() => {
    const indexes: number[] = []
    const step = direction === 'back' ? -1 : 1
    for (
      let index = historyIndex + step;
      index >= 0 && index < history.length && indexes.length < MAX_STEPS;
      index += step
    ) {
      indexes.push(index)
    }
    return indexes.map((index) => {
      const route = history[index]!
      return { index, route, tab: openTabForRoute(route) }
    })
  }, [direction, history, historyIndex])
  const titled = useTabTitles(useMemo(() => steps.flatMap(({ tab }) => tab ?? []), [steps]))
  const titles = new Map(titled.map((item) => [item.tab, item.title]))
  return (
    <>
      {steps.map(({ index, route, tab }) => (
        <ContextMenuItem key={index} onClick={() => go(index)}>
          {tab !== null ? <OpenTabIcon tab={tab} /> : null}
          <span className="min-w-0 truncate">
            {stepLabel(route, tab === null ? undefined : titles.get(tab), settings.dateFormat)}
          </span>
        </ContextMenuItem>
      ))}
    </>
  )
}

/** A step's name: a day by its date, a page by its tab title. */
function stepLabel(route: Route, tabTitle: string | undefined, dateFormat: DateFormat): string {
  switch (route.kind) {
    case 'today':
      return 'Today'
    case 'daily':
      return formatWeekdayShortDate(parseIsoDate(route.date), dateFormat)
    case 'note':
      return tabTitle ?? displayNoteTitle(route.path.slice(route.path.lastIndexOf('/') + 1, -3))
    case 'chat':
      return tabTitle ?? 'Chat'
    case 'settings':
    case 'graphs':
      return 'Settings'
    default:
      return tabTitle ?? ''
  }
}

import { Fragment, useEffect, useMemo, useState, type ReactElement } from 'react'
import { displayNoteTitle, type DateFormat } from '@kore/core'
import { ChevronRight } from '@/components/icons'
import { OpenTabIcon } from '@/components/open-tab-icon'
import { useTabTitles } from '@/hooks/use-open-tab-items'
import { formatWeekdayShortDate, parseIsoDate } from '@/lib/dates'
import { cn } from '@/lib/utils'
import { openTabForRoute } from '@/providers/open-tab'
import { usePaneIsActive } from '@/providers/panes-provider'
import { useSettings } from '@/providers/settings-provider'
import type { Route } from '@/routing/route'
import { useRouter } from '@/routing/router'

/** Steps shown behind the current page, and ahead of it. */
const BEHIND = 4
const AHEAD = 1
/** ⌘[ held this long shows the trail; a quick ⌘[ just goes back. */
const HOLD_MS = 300

/**
 * Where Back goes from here: a pill of the pages behind this one (and the one
 * ahead), shown while a two-finger swipe carries the page away, and while ⌘
 * stays down after ⌘[ or ⌘]. Each further ⌘[ steps back as it always does,
 * and the trail follows; clicking a step jumps straight there.
 */
export function HistoryTrail({ swiping }: { swiping: boolean }): ReactElement | null {
  const held = useHistoryKeysHeld()
  const { history } = useRouter()
  return (swiping || held) && history.length > 1 ? <TrailPill /> : null
}

function TrailPill(): ReactElement {
  const { history, historyIndex, go } = useRouter()
  const { settings } = useSettings()
  const first = Math.max(0, historyIndex - BEHIND)
  const routes = useMemo(
    () => history.slice(first, historyIndex + AHEAD + 1),
    [history, first, historyIndex],
  )
  const tabs = useMemo(() => routes.map((route) => openTabForRoute(route)), [routes])
  const titled = useTabTitles(useMemo(() => tabs.filter((tab) => tab !== null), [tabs]))
  const titles = new Map(titled.map((item) => [item.tab, item.title]))

  return (
    <nav
      aria-label="History"
      className="pointer-events-auto absolute bottom-8 left-1/2 z-20 flex max-w-[calc(100%-2rem)] -translate-x-1/2 items-center gap-1 rounded-full bg-popover p-1 shadow-md ring-1 ring-foreground/10 duration-150 ease-swift animate-in fade-in-0 zoom-in-95"
    >
      {routes.map((route, offset) => {
        const index = first + offset
        const tab = tabs[offset] ?? null
        const label = stepLabel(
          route,
          tab === null ? undefined : titles.get(tab),
          settings.dateFormat,
        )
        const current = index === historyIndex
        const landing = index === historyIndex - 1
        return (
          <Fragment key={index}>
            {offset > 0 ? (
              <ChevronRight aria-hidden className="size-3 shrink-0 text-text-muted" />
            ) : null}
            <button
              type="button"
              aria-current={current ? 'page' : undefined}
              disabled={current}
              onClick={() => go(index)}
              className={cn(
                'flex min-w-0 items-center gap-1.5 rounded-full px-3 py-1.5 text-sm font-medium text-text-secondary transition-colors duration-150 ease-swift hover:bg-surface-hover',
                landing && 'bg-accent-fill text-text-on-brand hover:bg-accent-fill',
                current && 'text-text-muted hover:bg-transparent',
              )}
            >
              {tab !== null ? <OpenTabIcon tab={tab} className="size-3.5 shrink-0" /> : null}
              <span className="max-w-40 truncate">{label}</span>
            </button>
          </Fragment>
        )
      })}
    </nav>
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

/** Whether ⌘ is still down a beat after ⌘[ or ⌘], in the active pane. */
function useHistoryKeysHeld(): boolean {
  const active = usePaneIsActive()
  const [held, setHeld] = useState(false)
  useEffect(() => {
    if (!active) {
      return
    }
    let timer: number | undefined
    const release = (): void => {
      window.clearTimeout(timer)
      timer = undefined
      setHeld(false)
    }
    const down = (event: KeyboardEvent): void => {
      if ((event.metaKey || event.ctrlKey) && (event.key === '[' || event.key === ']')) {
        timer ??= window.setTimeout(() => setHeld(true), HOLD_MS)
      }
    }
    const up = (event: KeyboardEvent): void => {
      if (event.key === 'Meta' || event.key === 'Control') {
        release()
      }
    }
    window.addEventListener('keydown', down, { capture: true })
    window.addEventListener('keyup', up, { capture: true })
    window.addEventListener('blur', release)
    return () => {
      window.removeEventListener('keydown', down, { capture: true })
      window.removeEventListener('keyup', up, { capture: true })
      window.removeEventListener('blur', release)
      release()
    }
  }, [active])
  return held
}

import { useDeferredValue, useState, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import { displayNoteTitle, suggestWikiTargets, type WikiSuggestion } from '@kore/core'
import { getIsComposing } from '@meowdown/core'
import {
  Calendar,
  Chat,
  Checklist,
  Graph,
  Layers,
  Note,
  Pencil,
  type Icon,
} from '@/components/icons'
import { SearchPill } from '@/components/ui/search-pill'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { todayIso } from '@/lib/dates'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { cn } from '@/lib/utils'
import { useGraph } from '@/providers/graph-provider'
import { usePaneIsActive } from '@/providers/panes-provider'
import { routeForPath, type Route } from '@/routing/route'
import { useRouter } from '@/routing/router'

/** The pages a new pane offers before anything is typed. */
const PICKS: readonly { label: string; icon: Icon; route: Route }[] = [
  { label: 'Today', icon: Pencil, route: { kind: 'today' } },
  { label: 'Chat', icon: Chat, route: { kind: 'chat' } },
  { label: 'Notes', icon: Note, route: { kind: 'allNotes', filter: { kind: 'all' } } },
  { label: 'Tasks', icon: Checklist, route: { kind: 'tasks' } },
  { label: 'Graph', icon: Graph, route: { kind: 'graphMap' } },
  { label: 'Canvases', icon: Layers, route: { kind: 'canvas', path: null } },
]

const RESULTS = 6

function routeForSuggestion(hit: WikiSuggestion): Route | null {
  if (hit.date !== null) {
    return { kind: 'daily', date: hit.date }
  }
  return hit.path === null ? null : routeForPath(hit.path)
}

/** Where a note lives, quietly, after its title: its folder path. */
function folderOf(path: string | null): string {
  if (path === null) {
    return ''
  }
  const slash = path.lastIndexOf('/')
  return slash === -1 ? '' : path.slice(0, slash).replaceAll('/', ' / ')
}

/**
 * What a pane opened empty shows (Mario, 2026-12-17: "un lanciatore"): a
 * search over the vault, the main pages one click away, and the notes edited
 * last. Whatever is picked opens in this pane.
 */
export function PaneLauncher(): ReactElement {
  const { navigate } = useRouter()
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const active = usePaneIsActive()
  const [query, setQuery] = useState('')
  const [highlight, setHighlight] = useState(0)
  const trimmed = useDeferredValue(query.trim())
  const today = todayIso()
  const { data: hits = [] } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'pane-launcher', trimmed, today],
    queryFn: () => suggestWikiTargets(trimmed, RESULTS),
    enabled: bridgeReady && graph !== null,
  })
  const rows = hits.flatMap((hit) => {
    const route = routeForSuggestion(hit)
    return route === null ? [] : [{ hit, route }]
  })
  const open = (route: Route): void => {
    navigate(route, { focusEditor: true })
  }

  return (
    <div className="flex h-full flex-col items-center overflow-y-auto px-8 pb-8">
      {/* The picks sit high in a tall pane; in a short one this gap gives
        way first, so they never start below the fold. */}
      <div aria-hidden className="h-[18vh] min-h-12 shrink" />
      <div className="flex w-full max-w-md shrink-0 flex-col gap-6">
        <div
          onKeyDown={(event) => {
            if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
              event.preventDefault()
              const step = event.key === 'ArrowDown' ? 1 : -1
              setHighlight((current) => Math.max(0, Math.min(rows.length - 1, current + step)))
            } else if (event.key === 'Enter' && !getIsComposing()) {
              const row = rows[highlight] ?? rows[0]
              if (row !== undefined) {
                event.preventDefault()
                open(row.route)
              }
            }
          }}
        >
          <SearchPill
            value={query}
            onValueChange={(value) => {
              setQuery(value)
              setHighlight(0)
            }}
            label="Open in this pane"
            placeholder="Open a note, a page or a chat…"
            autoFocus={active}
            className="h-10 w-full"
          />
        </div>

        {trimmed === '' ? (
          <div className="grid grid-cols-3 gap-2">
            {PICKS.map((pick) => (
              <button
                key={pick.label}
                type="button"
                onClick={() => {
                  open(pick.route)
                }}
                className="flex flex-col items-center gap-2 rounded-xl px-2 py-3 text-xs font-medium text-text-muted transition-colors hover:bg-surface-hover hover:text-text"
              >
                <span className="flex size-9 items-center justify-center rounded-full bg-surface-hover">
                  <pick.icon aria-hidden className="size-4" />
                </span>
                {pick.label}
              </button>
            ))}
          </div>
        ) : null}

        {rows.length > 0 ? (
          <div className="flex flex-col gap-px">
            <div className="px-3 pb-1 text-[11px] font-medium text-text-muted">
              {trimmed === '' ? 'Recent' : 'Notes'}
            </div>
            {rows.map(({ hit, route }, index) => (
              <button
                key={`${hit.path ?? hit.target}:${hit.alias ?? ''}`}
                type="button"
                onClick={() => {
                  open(route)
                }}
                onPointerEnter={() => {
                  setHighlight(index)
                }}
                className={cn(
                  'flex h-9 items-center gap-2.5 rounded-lg px-3 text-left text-[13px] text-text transition-colors',
                  trimmed !== '' && index === highlight
                    ? 'bg-surface-hover'
                    : 'hover:bg-surface-hover',
                )}
              >
                {hit.date === null ? (
                  <Note aria-hidden className="size-3.5 shrink-0 text-text-muted" />
                ) : (
                  <Calendar aria-hidden className="size-3.5 shrink-0 text-text-muted" />
                )}
                <span className="min-w-0 truncate font-medium">
                  {displayNoteTitle(hit.alias ?? hit.title)}
                </span>
                <span className="ml-auto min-w-0 shrink truncate text-xs text-text-muted">
                  {folderOf(hit.path)}
                </span>
              </button>
            ))}
          </div>
        ) : null}
      </div>
    </div>
  )
}

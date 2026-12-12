import { useMemo, useState, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import { displayNoteTitle, foldTag, getGraphMap, noteFileStem, type GraphMapNode } from '@kore/core'
import { PageLoading } from '@/components/page-loading'
import { SearchPill } from '@/components/ui/search-pill'
import { Switch } from '@/components/ui/switch'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { tagColorCss } from '@/lib/graph-colors'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'
import { routeForPath } from '@/routing/route'
import { GraphMapCanvas, type CanvasNode } from './graph-map-canvas'
import { focusedGraphView } from './graph-map-focus'

/** The label a node renders: title, else the daily date, else the file stem. */
function nodeLabel(node: GraphMapNode): string {
  if (node.dailyDate !== null) {
    return node.dailyDate
  }
  return displayNoteTitle(node.title === '' ? noteFileStem(node.path) : node.title)
}

interface GraphMapScreenProps {
  /** A note to open focused on (the local graph's "Open in Graph"), or null. */
  focus?: string | null
}

/**
 * The Graph view: the whole graph's notes and resolved wiki links as a
 * force-directed map (docs/roadmap.md). Everything is computed locally from
 * the index — pan/zoom to explore, hover to spotlight a note's
 * neighborhood, drag to rearrange, click to open the note. Daily notes are
 * hidden by default (they mostly orbit as unlinked satellites and drown the
 * idea structure); the toggle brings them in, edges included.
 */
export function GraphMapScreen({ focus = null }: GraphMapScreenProps): ReactElement {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const navigateNoteLink = useNoteLinkNavigation()
  const [showDailies, setShowDailies] = useState(false)
  const [query, setQuery] = useState('')
  // The local view (B03a): ⌥-clicking a node focuses its neighborhood;
  // ⌥-clicking it again — or Show all — returns to the whole map. Click
  // alone keeps opening the note, untouched.
  const [focusId, setFocusId] = useState<string | null>(focus)

  const { data, isError } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'graph-map'],
    queryFn: getGraphMap,
    enabled: bridgeReady && graph !== null,
  })

  const view = useMemo(() => {
    if (data === undefined) {
      return null
    }
    const nodes: CanvasNode[] = data.nodes
      // A focused daily stays, or hiding dailies would unfocus it.
      .filter((node) => showDailies || node.dailyDate === null || node.path === focusId)
      .map((node) => ({
        id: node.path,
        label: nodeLabel(node),
        inbound: node.inbound,
        isDaily: node.dailyDate !== null,
        // One hue per first tag: clusters that share a topic read as one
        // color. Untagged notes keep the neutral fill.
        color: node.tag === null ? null : tagColorCss(foldTag(node.tag)),
      }))
    const kept = new Set(nodes.map((node) => node.id))
    const edges = data.edges
      .filter((edge) => kept.has(edge.source) && kept.has(edge.target))
      .map((edge) => ({ source: edge.source, target: edge.target, weight: edge.weight }))
    return { nodes, edges }
  }, [data, showDailies, focusId])

  const shown = useMemo(
    () => (view === null ? null : focusedGraphView(view, focusId)),
    [view, focusId],
  )
  const focusNode =
    focusId === null || shown === view
      ? null
      : (view?.nodes.find((node) => node.id === focusId) ?? null)

  // The header search lights matching notes up in place — a filter would
  // tear the layout apart, a highlight keeps the neighborhood readable.
  const matches = useMemo(() => {
    const folded = query.trim().toLowerCase()
    if (folded === '' || shown === null) {
      return null
    }
    return new Set(
      shown.nodes
        .filter(
          (node) =>
            node.label.toLowerCase().includes(folded) || node.id.toLowerCase().includes(folded),
        )
        .map((node) => node.id),
    )
  }, [shown, query])

  if (isError) {
    return (
      <p role="alert" className="px-6 py-8 text-sm text-text-muted">
        Couldn’t load the graph.
      </p>
    )
  }
  if (view === null || shown === null) {
    return <PageLoading label="Loading graph" className="h-full" />
  }

  return (
    <div className="flex h-full min-h-0 flex-col">
      <div className="flex flex-none items-baseline gap-3 py-5 pr-7 pl-12">
        <h1 className="app-bar-title text-text">Graph</h1>
        <span className="whitespace-nowrap text-xs text-text-muted">
          {shown.nodes.length} notes · {shown.edges.length} links
          {matches === null ? '' : ` · ${matches.size} highlighted`}
        </span>
        {focusNode === null ? null : (
          <span className="flex min-w-0 items-baseline gap-1.5 whitespace-nowrap text-xs text-text-secondary">
            focused on <span className="truncate font-medium text-text">{focusNode.label}</span>
            <button
              type="button"
              onClick={() => {
                setFocusId(null)
              }}
              className="rounded-sm font-medium text-[var(--accent)] hover:underline"
            >
              Show all
            </button>
          </span>
        )}
        <SearchPill
          label="Highlight notes"
          value={query}
          onValueChange={setQuery}
          className="ml-auto w-48 self-center"
        />
        <label className="clear-pane-corner flex items-center gap-1.5 self-center whitespace-nowrap text-[13px] font-medium text-text-secondary">
          <Switch size="sm" checked={showDailies} onCheckedChange={setShowDailies} />
          Daily notes
        </label>
      </div>

      {view.nodes.length === 0 ? (
        <p className="px-6 py-8 text-sm text-text-muted">
          Nothing to map yet — link some notes with [[wiki links]].
        </p>
      ) : (
        <div className="min-h-0 flex-1">
          <GraphMapCanvas
            nodes={shown.nodes}
            edges={shown.edges}
            matches={matches}
            onOpen={(path, openInSplit) => {
              navigateNoteLink({ target: routeForPath(path), openInSplit })
            }}
            onFocus={(path) => {
              setFocusId((current) => (current === path ? null : path))
            }}
          />
        </div>
      )}
    </div>
  )
}

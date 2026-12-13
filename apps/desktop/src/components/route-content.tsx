import {
  lazy,
  Suspense,
  useDeferredValue,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  type ReactElement,
} from 'react'
import { PaneErrorBoundary } from '@/components/pane-error-boundary'
import { PageLoading } from '@/components/page-loading'
import { ChatScreen } from '@/components/chat/chat-screen'
import { DailyView } from '@/components/daily-view'
import { SearchRoute } from '@/components/search-route'
import { useSwipeBack } from '@/components/swipe-back'
import { RevealedWarmNoteContext, WarmNoteViews } from '@/components/warm-note-views'
import { pageChangeAnimates, playPageEntrance } from '@/routing/page-entrance'
import { routesEqual, type Route } from '@/routing/route'
import { RouterAt, useRouter } from '@/routing/router'
import { ScrollRestored } from '@/routing/scroll-restore'

// The routes below are reached deliberately, never on boot. Statically imported they
// all landed in `desktop-root`, which `warmPlatformRoot` fetches during
// startup. The four eager ones above are the routes the app opens into (the
// daily stream, a note, a search hand-off) and the chat the right rail shows,
// so they stay in the boot chunk. All Notes and Tasks are one keystroke away,
// so their chunks are fetched once the first screen has painted
// ({@link prefetchKeystrokeRoutes}) and the keystroke still lands instantly.
const loadAllNotesScreen = () => import('@/components/all-notes/all-notes-screen')
const loadTasksScreen = () => import('@/components/tasks/tasks-screen')
const AllNotesScreen = lazy(() =>
  loadAllNotesScreen().then((module) => ({ default: module.AllNotesScreen })),
)
const TasksScreen = lazy(() =>
  loadTasksScreen().then((module) => ({ default: module.TasksScreen })),
)
const BaseScreen = lazy(() =>
  import('@/components/bases/base-screen').then((module) => ({ default: module.BaseScreen })),
)
const CanvasScreen = lazy(() =>
  import('@/components/canvas/canvas-screen').then((module) => ({
    default: module.CanvasScreen,
  })),
)
const FileScreen = lazy(() =>
  import('@/components/file-screen/file-screen').then((module) => ({
    default: module.FileScreen,
  })),
)
const BrowserPane = lazy(() =>
  import('@/components/browser/browser-pane').then((module) => ({ default: module.BrowserPane })),
)
const LocalGraphScreen = lazy(() =>
  import('@/components/context-sidebar/local-graph-screen').then((module) => ({
    default: module.LocalGraphScreen,
  })),
)
const LibraryFileScreen = lazy(() =>
  import('@/components/library/library-file-screen').then((module) => ({
    default: module.LibraryFileScreen,
  })),
)
const GraphMapScreen = lazy(() =>
  import('@/components/graph-map/graph-map-screen').then((module) => ({
    default: module.GraphMapScreen,
  })),
)
const InsightsScreen = lazy(() =>
  import('@/components/insights/insights-screen').then((module) => ({
    default: module.InsightsScreen,
  })),
)
const MemoryScreen = lazy(() =>
  import('@/components/memory/memory-screen').then((module) => ({
    default: module.MemoryScreen,
  })),
)
const ActivityScreen = lazy(() =>
  import('@/components/activity/activity-screen').then((module) => ({
    default: module.ActivityScreen,
  })),
)
const TrashScreen = lazy(() =>
  import('@/components/trash/trash-screen').then((module) => ({
    default: module.TrashScreen,
  })),
)
const SettingsScreen = lazy(() =>
  import('@/components/settings-screen').then((module) => ({ default: module.SettingsScreen })),
)

/**
 * The route → view mapping (Plan 06): the single place a {@link Route} kind
 * becomes a workspace surface. Daily routes render the chronological stream; a
 * `note` route renders one ordinary note as a first-class editable pane (lazy,
 * so ⌘N's fresh path opens before any file exists). Extracted from the
 * workspace shell so this seam — the contract that non-daily notes are just as
 * editable as daily ones — is directly testable. The daily stream owns live
 * today tracking so route arrivals and the highlighted current day use the
 * same clock. Every route renders inside a {@link PaneErrorBoundary}, so a
 * crash in one note or view stays in its pane instead of blanking the app.
 */
export function RouteContent(): ReactElement {
  const { route, backRoute, canBack, viewBack, back } = useRouter()
  useEffect(() => prefetchKeystrokeRoutes(), [])
  const surface = useRef<HTMLDivElement>(null)
  // The page a swipe lands on has slid in already, so it plays no entrance.
  const swipeLanding = useRef<Route | null>(null)
  // A zoomed block steps out on Back instead of leaving the page, so the
  // swipe, which shows the page leaving, waits until it has.
  const swipe = useSwipeBack(surface, {
    enabled: canBack && !viewBack && backRoute !== null,
    onCommit: () => {
      swipeLanding.current = backRoute
      back()
    },
  })
  // A new page shows in the commit that brings it, and settles in on top.
  const shownRoute = useRef(route)
  useLayoutEffect(() => {
    const from = shownRoute.current
    const landing = swipeLanding.current
    shownRoute.current = route
    swipeLanding.current = null
    const slidIn = landing !== null && routesEqual(landing, route)
    if (surface.current !== null && !slidIn && pageChangeAnimates(from, route)) {
      playPageEntrance(surface.current)
    }
  }, [route])
  const notePath = route.kind === 'note' ? route.path : null
  const backNotePath = backRoute?.kind === 'note' ? backRoute.path : null
  const swiping = swipe !== 'idle'
  // Any page Back lands on that is not a warm note is built only once a
  // swipe shows it: deferred, so building it (the daily stream is heavy)
  // yields to the frames of the slide instead of freezing its start.
  const drawBack = useDeferredValue(swiping)
  // The page on screen and the warm notes do not change while a swipe
  // starts and ends, so they are not re-rendered when it does.
  const warmNotes = useMemo(
    () => <WarmNoteViews activePath={notePath} backPath={backNotePath} />,
    [notePath, backNotePath],
  )
  const page = useMemo(
    () =>
      notePath === null ? (
        <div className="kore-swipe-page h-full">
          <PaneErrorBoundary
            resetKey={JSON.stringify(route)}
            surface={route.kind}
            path={'path' in route ? route.path : null}
          >
            <Suspense fallback={<PageLoading className="h-full" />}>
              <RouteView />
            </Suspense>
          </PaneErrorBoundary>
        </div>
      ) : null,
    [notePath, route],
  )
  return (
    // `data-swipe` is the swipe's own, set by useSwipeBack.
    <div ref={surface} className="relative h-full overflow-hidden">
      {/* Note routes render through the pane's warm notes, so a tab shown
          again is not rebuilt; every other route renders here. */}
      <RevealedWarmNoteContext value={swiping ? backNotePath : null}>
        {warmNotes}
      </RevealedWarmNoteContext>
      {swiping && drawBack && backRoute !== null && backRoute.kind !== 'note' ? (
        <div aria-hidden inert className="absolute inset-0">
          <RouterAt route={backRoute}>
            <Suspense fallback={null}>
              <RouteView />
            </Suspense>
          </RouterAt>
        </div>
      ) : null}
      {page}
    </div>
  )
}

// Long enough for the first screen to paint and settle, short enough that a
// user reaching for ⌘-shortcuts right after launch rarely beats it.
const KEYSTROKE_ROUTE_PREFETCH_DELAY_MS = 1500

/**
 * Fetch the keystroke-reachable lazy routes off the boot path, once. Returns
 * the cleanup that cancels a prefetch that has not started yet.
 */
function prefetchKeystrokeRoutes(): () => void {
  const timer = window.setTimeout(() => {
    void loadAllNotesScreen()
    void loadTasksScreen()
  }, KEYSTROKE_ROUTE_PREFETCH_DELAY_MS)
  return () => window.clearTimeout(timer)
}

/**
 * The switch itself. Split out so the `Suspense` boundary wraps every branch
 * without indenting the whole mapping, and so a lazy branch cannot be added
 * without one. `null` is the right fallback: these routes are opened
 * deliberately, and a spinner for one frame reads as jank rather than progress.
 */
function RouteView(): ReactElement | null {
  const { route } = useRouter()
  switch (route.kind) {
    case 'today':
      return <DailyView target={{ kind: 'today' }} />
    case 'daily':
      // The router normalizes daily routes (see normalizeRoute), so the date
      // is a real calendar day by the time it reaches a view.
      return <DailyView target={{ kind: 'date', date: route.date }} />
    case 'note':
      // Drawn by WarmNoteViews, beside this switch.
      return null
    case 'allNotes':
      // Owns its scroll container (virtualized table + fixed header), so no
      // ScrollRestored wrapper — same shape as the daily stream.
      return <AllNotesScreen filter={route.filter} />
    case 'notes':
      // The iPhone's Notes home; the Mac's home is its sidebar.
      return <AllNotesScreen filter={{ kind: 'all' }} />
    case 'tasks':
      // Owns its scroll container (a grouped list with a fixed header), so no
      // ScrollRestored wrapper — same shape as All Notes.
      return <TasksScreen />
    case 'search':
      return <SearchRoute query={route.query} />
    case 'chat':
      // Owns its scroll container (the message list pins to the bottom while
      // streaming), so no ScrollRestored wrapper — same shape as All Notes.
      return <ChatScreen />
    case 'insights':
      return (
        <ScrollRestored className="h-full overflow-auto">
          <InsightsScreen />
        </ScrollRestored>
      )
    case 'memory':
      return (
        <ScrollRestored className="h-full overflow-auto">
          <MemoryScreen />
        </ScrollRestored>
      )
    case 'activity':
      return (
        <ScrollRestored className="h-full overflow-auto">
          <ActivityScreen />
        </ScrollRestored>
      )
    case 'trash':
      return (
        <ScrollRestored className="h-full overflow-auto">
          <TrashScreen />
        </ScrollRestored>
      )
    case 'graphMap':
      // Owns its surface (a pan/zoom canvas), so no scroll wrapper.
      // Keyed by the focus so a new hand-off starts from that note's
      // neighborhood instead of whatever the screen was showing.
      return <GraphMapScreen key={route.focus ?? ''} focus={route.focus ?? null} />
    case 'browser':
      // Owns no scroll container — the embedded webview covers its host.
      return <BrowserPane />
    case 'base':
      // Owns its scroll container (wide tables scroll sideways inside it).
      return <BaseScreen path={route.path} view={route.view} />
    case 'canvas':
      // Owns its viewport: panning and zooming replace scrolling.
      return <CanvasScreen path={route.path} />
    case 'localGraph':
      // Owns its surface, like the full graph map.
      return <LocalGraphScreen key={route.path} path={route.path} />
    case 'file':
      // Owns its surface: the page scrolls inside its own frame.
      return <FileScreen key={route.path} path={route.path} />
    case 'library':
      // Owns its scroll container, like a base.
      return <LibraryFileScreen root={route.root} path={route.path} />
    case 'graphs':
    // The graph-switcher route is a mobile settings sub-screen; on desktop
    // graph switching lives in the sidebar footer, so it renders as the
    // same settings screen.
    case 'settings':
      // The main window draws Settings as a modal over the workspace
      // (SettingsModal), and its panes never see these routes. A note
      // window has no modal, so the screen fills it there.
      return <SettingsScreen />
  }
}

import type { ReactElement } from 'react'
import { foldTag } from '@kore/core'
import { BaseScreen } from '@/components/bases/base-screen'
import { CanvasScreen } from '@/components/canvas/canvas-screen'
import { FileScreen } from '@/components/file-screen/file-screen'
import { useToday } from '@/lib/use-today'
import { MobileTypePage } from '@/mobile/collection/mobile-type-page'
import { MobileAllNotes } from '@/mobile/screens/all-notes'
import { MobileChat } from '@/mobile/screens/chat'
import { MobileDaily } from '@/mobile/screens/daily'
import { MobileFolder } from '@/mobile/screens/folder'
import { MobileGraphs } from '@/mobile/screens/graphs'
import { MobileMemory } from '@/mobile/screens/memory'
import { MobileTrash } from '@/mobile/screens/trash'
import { MobileNote } from '@/mobile/screens/note'
import { MobileNotesHome } from '@/mobile/screens/notes-home'
import { MobileSettings } from '@/mobile/screens/settings'
import { MobileTasks } from '@/mobile/screens/tasks'
import type { AllNotesFilters } from '@/mobile/search-filters/filter-state'
import { isDesktopOnlyRoute } from '@/routing/route'
import type { Route } from '@/routing/route'

interface MobileScreenProps {
  /**
   * The route this screen renders. A prop rather than `useRouter()` because
   * the stack ({@link MobileStack}) keeps more than one screen mounted at a
   * time — the current route plus the screen a back-swipe would reveal.
   */
  route: Route
  /** The All tab's search text (owned by the shell — survives navigation). */
  allQuery: string
  onAllQueryChange: (query: string) => void
  /** The All tab's badge filters (owned by the shell — survive navigation). */
  allFilters: AllNotesFilters
  onAllFiltersChange: (filters: AllNotesFilters) => void
  /** True when the global capture sheet asks Tasks to create today's task. */
  newTaskRequested?: boolean
  onNewTaskConsumed?: () => void
}

/**
 * The mobile route switch (Plan 19): the same typed `Route` history desktop
 * uses, one screen per route — the daily spine, notes, the All
 * tab (which also hosts `search` entries), the Tasks and Chat tabs, and the
 * pushed Settings / Graphs cards. Today is `useToday()`'s **live** date, so
 * an app left open overnight rolls to the new day's note at midnight instead
 * of editing yesterday's.
 */
export function MobileScreen({
  route,
  allQuery,
  onAllQueryChange,
  allFilters,
  onAllFiltersChange,
  newTaskRequested = false,
  onNewTaskConsumed = () => {},
}: MobileScreenProps): ReactElement {
  const today = useToday()

  // Desktop-only routes (the browser) share one honest fallback —
  // never a silent redirect to the daily screen.
  if (isDesktopOnlyRoute(route)) {
    return (
      <div className="flex h-full items-center justify-center px-6 text-sm text-text-muted">
        The built-in browser is available on desktop.
      </div>
    )
  }

  switch (route.kind) {
    // One stable key for the whole daily surface (today + any day): a day
    // change scrolls the carousel rather than remounting it.
    case 'daily':
      return <MobileDaily key="daily" date={route.date} />
    case 'note':
      return <MobileNote key={route.path} path={route.path} />
    case 'base':
      return <BaseScreen key={route.path ?? 'bases'} path={route.path} view={route.view} />
    case 'canvas':
      return <CanvasScreen key={route.path ?? 'canvases'} path={route.path} />
    case 'file':
      return <FileScreen key={route.path} path={route.path} />
    case 'notes':
      return <MobileNotesHome key="notes" />
    case 'allNotes':
      // A tag's route is its type page (the collection); every other
      // filter is the Notes tab.
      return route.filter.kind === 'tag' ? (
        <MobileTypePage key={foldTag(route.filter.tag)} tag={route.filter.tag} />
      ) : route.filter.kind === 'folder' ? (
        <MobileFolder key={`folder:${route.filter.folder}`} folder={route.filter.folder} />
      ) : (
        <MobileAllNotes
          query={allQuery}
          onQueryChange={onAllQueryChange}
          filters={allFilters}
          onFiltersChange={onAllFiltersChange}
        />
      )
    case 'search':
      // Mobile has no dedicated search surface: a search entry (shared
      // history shapes with desktop) renders as the All tab; the shell seeds
      // the live query from the entry.
      return (
        <MobileAllNotes
          query={allQuery}
          onQueryChange={onAllQueryChange}
          filters={allFilters}
          onFiltersChange={onAllFiltersChange}
        />
      )
    case 'tasks':
      return (
        <MobileTasks
          key="tasks"
          newTaskRequested={newTaskRequested}
          onNewTaskConsumed={onNewTaskConsumed}
        />
      )
    case 'chat':
      return <MobileChat key="chat" />
    case 'settings':
      return <MobileSettings key={`settings:${route.group ?? ''}`} group={route.group ?? null} />
    case 'graphs':
      return <MobileGraphs key="graphs" />
    case 'memory':
      return <MobileMemory key="memory" />
    case 'trash':
      return <MobileTrash key="trash" />
    default:
      return <MobileDaily key="daily" date={today} />
  }
}

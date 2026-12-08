import {
  isDaily,
  isTemplatePath,
  weekFromWeeklyPath,
  type OpenTab,
  type WorkspaceSurface,
} from '@kore/core'
import { isSettingsPage, routeForPath, routesEqual, type Route } from '@/routing/route'

/**
 * Identity of a strip tab, stable across pin toggles and mutable route state.
 * Notes key on path (weekly notes share one key), chats on conversation id,
 * and each workspace surface has at most one tab.
 */
export function tabKey(tab: OpenTab): string {
  switch (tab.kind) {
    case 'note':
      // Weeks share one tab, as days share the Daily surface: stepping a
      // week page ‹ › replaces it instead of opening a tab per week.
      return weekFromWeeklyPath(tab.path) !== null ? 'note:weekly' : `note:${tab.path}`
    case 'chat':
      return `chat:${tab.conversationId}`
    case 'base':
      return `base:${tab.path ?? ''}`
    case 'canvas':
      return `canvas:${tab.path ?? ''}`
    case 'localGraph':
      return `localGraph:${tab.path}`
    case 'file':
      return `file:${tab.path}`
    case 'library':
      return `library:${tab.root}:${tab.path}`
    case 'surface':
      // A folder page is a page of its own, like a base: each folder keeps
      // its own tab instead of replacing the All notes one.
      return tab.surface === 'allNotes' && tab.filter.kind === 'folder'
        ? `folder:${tab.filter.folder}`
        : `surface:${tab.surface}`
  }
}

/** True when two tabs address the same note, conversation, or surface. */
export function tabsEqual(left: OpenTab, right: OpenTab): boolean {
  return tabKey(left) === tabKey(right)
}

/** True when identity, route payload, and pin state are all unchanged. */
export function tabStateEqual(left: OpenTab, right: OpenTab): boolean {
  return (
    tabsEqual(left, right) &&
    left.pinned === right.pinned &&
    routesEqual(routeForOpenTab(left), routeForOpenTab(right))
  )
}

/** Apply the latest route payload without losing an existing pin. */
export function updateOpenTabRoute(current: OpenTab, incoming: OpenTab): OpenTab {
  return { ...incoming, pinned: current.pinned }
}

/**
 * Whether a note path belongs in the tab set at all. Daily notes use the
 * singleton Daily surface; templates are managed inside Settings. Untitled
 * notes intentionally join immediately and follow their birth rename later.
 */
export function isTabbableNotePath(path: string): boolean {
  return !isDaily(path) && !isTemplatePath(path)
}

/**
 * The tab a route opens or focuses. Chat identity lives in ChatProvider rather
 * than the router, so callers provide the active conversation id.
 */
export function openTabForRoute(
  route: Route,
  conversationId: string | null = null,
): OpenTab | null {
  if (isSettingsPage(route)) {
    return null
  }
  switch (route.kind) {
    case 'note':
      return isTabbableNotePath(route.path)
        ? { kind: 'note', path: route.path, pinned: false }
        : null
    case 'today':
      return { kind: 'surface', surface: 'daily', date: null, pinned: false }
    case 'daily':
      return { kind: 'surface', surface: 'daily', date: route.date, pinned: false }
    case 'allNotes':
    case 'notes':
      return {
        kind: 'surface',
        surface: 'allNotes',
        filter: route.kind === 'notes' ? { kind: 'all' } : route.filter,
        pinned: false,
      }
    case 'search':
      return { kind: 'surface', surface: 'search', query: route.query, pinned: false }
    case 'chat':
      return conversationId === null ? null : { kind: 'chat', conversationId, pinned: false }
    case 'base':
      return { kind: 'base', path: route.path, view: route.view, pinned: false }
    case 'canvas':
      return { kind: 'canvas', path: route.path, pinned: false }
    case 'localGraph':
      return { kind: 'localGraph', path: route.path, pinned: false }
    case 'file':
      return { kind: 'file', path: route.path, pinned: false }
    case 'library':
      return { kind: 'library', root: route.root, path: route.path, pinned: false }
    case 'tasks':
    case 'insights':
    case 'memory':
    case 'activity':
    case 'graphMap':
    case 'terminal':
    case 'browser':
      return { kind: 'surface', surface: route.kind, pinned: false }
  }
}

/** Navigate target for a tab click. */
export function routeForOpenTab(tab: OpenTab): Route {
  if (tab.kind === 'note') {
    return routeForPath(tab.path)
  }
  if (tab.kind === 'chat') {
    return { kind: 'chat' }
  }
  if (tab.kind === 'base') {
    return { kind: 'base', path: tab.path, view: tab.view }
  }
  if (tab.kind === 'canvas') {
    return { kind: 'canvas', path: tab.path }
  }
  if (tab.kind === 'localGraph') {
    return { kind: 'localGraph', path: tab.path }
  }
  if (tab.kind === 'file') {
    return { kind: 'file', path: tab.path }
  }
  if (tab.kind === 'library') {
    return { kind: 'library', root: tab.root, path: tab.path }
  }
  switch (tab.surface) {
    case 'daily':
      return tab.date === null ? { kind: 'today' } : { kind: 'daily', date: tab.date }
    case 'allNotes':
      return { kind: 'allNotes', filter: tab.filter }
    case 'search':
      return { kind: 'search', query: tab.query }
    case 'tasks':
      return { kind: 'tasks' }
    case 'insights':
      return { kind: 'insights' }
    case 'memory':
      return { kind: 'memory' }
    case 'activity':
      return { kind: 'activity' }
    case 'graphMap':
      return { kind: 'graphMap' }
    case 'terminal':
      return { kind: 'terminal' }
    case 'browser':
      return { kind: 'browser' }
  }
}

/** Strip (and tooltip) labels for workspace-surface tabs. */
export const SURFACE_TAB_LABEL: Record<WorkspaceSurface, string> = {
  daily: 'Daily notes',
  allNotes: 'All notes',
  search: 'Search',
  tasks: 'Tasks',
  insights: 'Insights',
  memory: 'Memory',
  activity: 'Activity',
  graphMap: 'Graph',
  terminal: 'Terminal',
  browser: 'Browser',
}

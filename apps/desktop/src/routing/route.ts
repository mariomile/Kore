/**
 * Typed product routes (Plan 06). These are app states, not page names — the
 * integration point for navigation, back/forward history, and later deep links
 * and CLI `open` (Plan 14).
 *
 * Note identity is the graph-relative path in the first wave (Plan 03), so the
 * note route carries `path` — the reserved frontmatter `id` can join it later
 * without breaking the shape.
 */
import {
  dailyPath,
  dateFromDailyPath,
  isDaily,
  weekFromWeeklyPath,
  weeklyPath,
  type IsoWeek,
  type NoteListFilter,
} from '@kore/core'
import { isIsoDate } from '@/lib/dates'

/**
 * Settings pages. Keep in lockstep with {@link SETTINGS_GROUPS} in
 * `components/settings/sections.ts` — the Mac screen treats an unknown or
 * missing id as the first page.
 */
export type SettingsRouteGroup =
  | 'sync'
  | 'agents'
  | 'integrations'
  | 'ai'
  | 'appearance'
  | 'writing'
  | 'vault'
  | 'about'

export type Route =
  | { kind: 'today' }
  | { kind: 'daily'; date: string }
  | { kind: 'note'; path: string }
  | { kind: 'allNotes'; filter: NoteListFilter }
  // The iPhone Notes tab's home: search, the pinned folders and types, and a
  // row into All notes. The Mac shows All notes for it (its sidebar is the home).
  | { kind: 'notes' }
  | { kind: 'search'; query: string }
  | { kind: 'tasks' }
  | { kind: 'chat' }
  | { kind: 'insights' }
  /** What a cyber-brain vault remembers (Plan 35): NOW, loops, decisions, runs. */
  | { kind: 'memory' }
  // The vault's activity log: what you and each agent changed (Plan 33).
  | { kind: 'activity' }
  // Notes deleted on any device that Kore Cloud still keeps, to restore.
  | { kind: 'trash' }
  // The link map over the whole graph (not the graph *switcher* below).
  // `focus` opens it on one note's neighborhood (the note sidebar's local
  // graph hands off here).
  | { kind: 'graphMap'; focus?: string }
  // Optional `group` selects a Settings page. Omitted, the Mac shows the
  // first page and the iPhone shows the list of pages.
  | { kind: 'settings'; group?: SettingsRouteGroup }
  // The graph-switcher screen — a mobile settings sub-screen; desktop renders
  // it as the settings screen (its switcher lives in the sidebar footer).
  | { kind: 'graphs' }
  // Desktop-only built-in browser (an embedded child webview; one shared
  // session with the context rail's Browser panel).
  | { kind: 'browser' }
  // An Obsidian base (`.base` file), read-only. A null `path` lists every
  // base in the vault; a null `view` shows the base's first view.
  | { kind: 'base'; path: string | null; view: string | null }
  // A canvas board (`.canvas` file), editable on the Mac. A null `path` lists
  // every canvas in the vault.
  | { kind: 'canvas'; path: string | null }
  // One note's local graph as a page of its own: the Details panel's Local
  // graph section opened into the workspace (a tab, or a pane beside the note).
  | { kind: 'localGraph'; path: string }
  // A vault file read as a page of its own: an HTML page (in a sandboxed
  // frame) or a PDF. `fileScreenRoute` decides which files get one.
  | { kind: 'file'; path: string }
  // A markdown file from the Library (a coding agent's home folder such as
  // `~/.claude`), read-only. `root` is the folder's id.
  | { kind: 'library'; root: string; path: string }
  // A split tab on screen: its panes, each with a router of its own. Only the
  // main router goes here.
  | { kind: 'split'; id: string }
  // A pane just opened: it asks what to show (Mario, 2026-12-17). Only a
  // split's pane goes here.
  | { kind: 'launcher' }

/** A route that addresses one concrete note, including a dated daily note. */
export type NoteRoute = Extract<Route, { kind: 'daily' | 'note' }>

/**
 * A week's note route. A weekly note is an ordinary note at
 * `weekly/YYYY-Www.md` (see `@kore/core` weekly.ts); the note pane draws its
 * week header from the path.
 */
export function weeklyRoute(week: IsoWeek): Extract<Route, { kind: 'note' }> {
  return { kind: 'note', path: weeklyPath(week) }
}

/** Does the route open a weekly note (any week)? */
export function isWeeklyNoteRoute(route: Route): boolean {
  return route.kind === 'note' && weekFromWeeklyPath(route.path) !== null
}

/** The Settings route for one page, or for Settings itself when omitted. */
export function settingsRoute(group?: SettingsRouteGroup): Extract<Route, { kind: 'settings' }> {
  return group === undefined ? { kind: 'settings' } : { kind: 'settings', group }
}

/** The Settings page a route names, or null (Settings itself, or not Settings). */
export function settingsGroupOf(route: Route): SettingsRouteGroup | null {
  return route.kind === 'settings' ? (route.group ?? null) : null
}

/**
 * Routes only the desktop surface can render (a local PTY, a child
 * webview). The one predicate every surface derives desktop-only-ness from
 * — the mobile tree's fallback screen, its layer keys, and the command
 * guards — so adding the next desktop-only route touches exactly this line.
 */
export function isDesktopOnlyRoute(route: Route): boolean {
  return route.kind === 'browser'
}

/**
 * Desktop settings takes over the window as a full page, not a workspace tab.
 * The `graphs` route is the mobile graph-switcher; on desktop it renders as
 * the same settings page.
 */
export function isSettingsPage(
  route: Route,
): route is Extract<Route, { kind: 'settings' | 'graphs' }> {
  return route.kind === 'settings' || route.kind === 'graphs'
}

/** Structural route equality (used to avoid pushing no-op history entries). */
export function routesEqual(a: Route, b: Route): boolean {
  if (a.kind !== b.kind) {
    return false
  }
  switch (a.kind) {
    case 'today':
    case 'notes':
    case 'tasks':
    case 'chat':
    case 'insights':
    case 'memory':
    case 'activity':
    case 'trash':
    case 'graphs':
    case 'browser':
    case 'launcher':
      return true
    case 'split':
      return a.id === (b as Extract<Route, { kind: 'split' }>).id
    case 'graphMap':
      return a.focus === (b as Extract<Route, { kind: 'graphMap' }>).focus
    case 'settings':
      return settingsGroupOf(a) === settingsGroupOf(b)
    case 'daily':
      return a.date === (b as Extract<Route, { kind: 'daily' }>).date
    case 'note':
      return a.path === (b as Extract<Route, { kind: 'note' }>).path
    case 'allNotes': {
      const other = b as Extract<Route, { kind: 'allNotes' }>
      return (
        a.filter.kind === other.filter.kind &&
        (a.filter.kind !== 'all' ||
          (other.filter.kind === 'all' && a.filter.tag === other.filter.tag)) &&
        (a.filter.kind !== 'tag' ||
          (other.filter.kind === 'tag' && a.filter.tag === other.filter.tag)) &&
        (a.filter.kind !== 'folder' ||
          (other.filter.kind === 'folder' && a.filter.folder === other.filter.folder))
      )
    }
    case 'search':
      return a.query === (b as Extract<Route, { kind: 'search' }>).query
    case 'base': {
      const other = b as Extract<Route, { kind: 'base' }>
      return a.path === other.path && a.view === other.view
    }
    case 'canvas':
      return a.path === (b as Extract<Route, { kind: 'canvas' }>).path
    case 'localGraph':
      return a.path === (b as Extract<Route, { kind: 'localGraph' }>).path
    case 'file':
      return a.path === (b as Extract<Route, { kind: 'file' }>).path
    case 'library': {
      const other = b as Extract<Route, { kind: 'library' }>
      return a.root === other.root && a.path === other.path
    }
  }
}

/**
 * The route a resolved note path navigates to: a real-calendar daily date opens
 * the daily view; anything else — including a `daily/…` file whose name is a
 * well-formed but impossible date (e.g. `2026-02-31`), which `dailyPath` would
 * reject — opens as a plain note so navigation can never crash the workspace.
 */
export function routeForPath(path: string): NoteRoute {
  const date = isDaily(path) ? dateFromDailyPath(path) : null
  return date !== null && isIsoDate(date) ? { kind: 'daily', date } : { kind: 'note', path }
}

/**
 * The daily date a route is anchored on: today's date for the `today` route
 * (hence the `today` parameter), the route's own date for `daily/:date`, and
 * null for any route that isn't a daily view (notes, search, chat, settings).
 */
function dailyDateForRoute(route: Route, today: string): string | null {
  switch (route.kind) {
    case 'today':
      return today
    case 'daily':
      return route.date
    default:
      return null
  }
}

/**
 * The daily date the user is *effectively* working on: the day focused in the
 * daily stream when there is one, otherwise the route's own daily date. Null
 * when the route isn't a daily view, where the focused day is irrelevant.
 *
 * The stream keeps a single `daily/:date` route as focus moves between days, so
 * the focused day — not the routed one — is what both the context sidebar and
 * note-scoped commands must point at. This is the one place that precedence
 * lives, so those two surfaces can never disagree about which day they target.
 */
export function effectiveDailyDate(
  route: Route,
  today: string,
  focusedDailyDate: string | null,
): string | null {
  const routed = dailyDateForRoute(route, today)
  return routed === null ? null : (focusedDailyDate ?? routed)
}

/**
 * The note file a route is editing — what note-scoped commands (pin, …) act
 * on: a note route's path, a daily route's file (today's for the `today`
 * route), and null for screens that edit no note (search, chat, settings).
 */
export function notePathForRoute(route: Route, today: string): string | null {
  if (route.kind === 'note') {
    return route.path
  }
  const daily = dailyDateForRoute(route, today)
  return daily === null ? null : dailyPath(daily)
}

/**
 * The note file the user is currently working in. Daily views resolve through
 * the focused stream day; all other routes use their directly addressed note.
 * This is the shared target for note-scoped commands and transient note chrome
 * such as Find, so neither can drift to a different virtualized day.
 */
export function focusedNotePathForRoute(
  route: Route,
  today: string,
  focusedDailyDate: string | null,
): string | null {
  const daily = effectiveDailyDate(route, today, focusedDailyDate)
  return daily !== null ? dailyPath(daily) : notePathForRoute(route, today)
}

/**
 * The invariant the router maintains on every entry: a `daily` route never
 * carries an impossible calendar date past the boundary (`dailyPath` would
 * throw on one downstream). A malformed date collapses to the `today` route —
 * the same anchoring the stream would choose — so views consuming
 * {@link useRouter} can trust `route.date` without re-validating it.
 */
export function normalizeRoute(route: Route): Route {
  return route.kind === 'daily' && !isIsoDate(route.date) ? { kind: 'today' } : route
}

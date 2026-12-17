import { z } from 'zod'
import { noteListFilterSchema, type NoteListFilter } from '../indexing/note-list-filter'
import { call } from '../ipc/invoke'
import { weekFromWeeklyPath } from '../graph/weekly'
import { normalizeSizes, paneLeaves, type PaneTree } from './pane-tree'

/**
 * The main window's workspace layout: per graph, the columns of panes and the
 * tabs each pane restores at launch. It is session state, persisted in its own
 * document (`workspace_layout_*`) rather than in the user settings, because it
 * changes on every navigation and the settings do not.
 */

/**
 * Singleton workspace pages that join notes and conversations in the desktop
 * tab strip. Route payloads such as the focused daily date, collection tag, or
 * search query live on the corresponding tab while identity remains the
 * surface name. Settings is a full-page workspace, not a tab, so it is not a
 * surface here.
 */
export const workspaceSurfaceSchema = z.enum([
  'daily',
  'allNotes',
  'search',
  'tasks',
  'insights',
  'memory',
  'activity',
  'trash',
  'graphMap',
  'browser',
])

export type WorkspaceSurface = z.infer<typeof workspaceSurfaceSchema>

export interface OpenNoteTab {
  kind: 'note'
  path: string
  pinned: boolean
}

export interface OpenChatTab {
  kind: 'chat'
  conversationId: string
  pinned: boolean
}

export interface OpenDailyTab {
  kind: 'surface'
  surface: 'daily'
  date: string | null
  pinned: boolean
}

export interface OpenAllNotesTab {
  kind: 'surface'
  surface: 'allNotes'
  filter: NoteListFilter
  pinned: boolean
}

export interface OpenSearchTab {
  kind: 'surface'
  surface: 'search'
  query: string
  pinned: boolean
}

export interface OpenStaticSurfaceTab {
  kind: 'surface'
  surface: Exclude<WorkspaceSurface, 'daily' | 'allNotes' | 'search'>
  pinned: boolean
}

export type OpenSurfaceTab = OpenDailyTab | OpenAllNotesTab | OpenSearchTab | OpenStaticSurfaceTab

/**
 * An Obsidian base (`.base` file) or, with a null `path`, the list of every
 * base in the vault. `view` is the selected view's name (null: the first).
 */
export interface OpenBaseTab {
  kind: 'base'
  path: string | null
  view: string | null
  pinned: boolean
}

/** An Obsidian canvas (`.canvas` file) or, with a null `path`, every canvas. */
export interface OpenCanvasTab {
  kind: 'canvas'
  path: string | null
  pinned: boolean
}

/**
 * One note's local graph opened as a page of its own, out of the Details
 * panel. Keyed by the note, like a base by its file: each note's map keeps its
 * own tab.
 */
export interface OpenLocalGraphTab {
  kind: 'localGraph'
  path: string
  pinned: boolean
}

/**
 * A vault file read as a page of its own: an HTML page (sandboxed by the
 * `kore-asset` protocol) or a PDF. Keyed by its path, like a canvas.
 */
export interface OpenFileTab {
  kind: 'file'
  path: string
  pinned: boolean
}

/**
 * A markdown file from the Library (a coding agent's home folder such as
 * `~/.claude`), shown read-only. `root` is the folder's id, `path` the file
 * relative to it.
 */
export interface OpenLibraryTab {
  kind: 'library'
  root: string
  path: string
  pinned: boolean
}

/** A tab that shows one page: everything but a split. */
export type OpenPageTab =
  | OpenNoteTab
  | OpenChatTab
  | OpenSurfaceTab
  | OpenBaseTab
  | OpenCanvasTab
  | OpenLocalGraphTab
  | OpenFileTab
  | OpenLibraryTab

/**
 * A tab holding several pages at once (Mario, 2026-12-17: "lo split è una
 * tab", Arc style). Its panes tile freely; each shows one page (null: the
 * launcher of a pane just opened) and keeps its own history while it lives.
 */
export interface OpenSplitTab {
  kind: 'split'
  id: string
  tree: PaneTree<OpenPageTab>
  /** The pane the chrome follows when this tab comes back. */
  activePane: string
  pinned: boolean
}

export type OpenTab = OpenPageTab | OpenSplitTab

/** The workspace's tabs (sidebar or strip order) and the one on screen. */
export interface WorkspaceTabs {
  readonly tabs: OpenTab[]
  /** `openTabKey` of the active tab, or null when it has none yet. */
  readonly activeKey: string | null
}

/**
 * Identity of a tab, stable across pin toggles and mutable route state.
 * Notes key on path (weekly notes share one key), chats on conversation id,
 * each workspace surface has at most one tab, a split on its own id.
 */
export function openTabKey(tab: OpenTab): string {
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
    case 'split':
      return `split:${tab.id}`
    case 'surface':
      // A folder page is a page of its own, like a base: each folder keeps
      // its own tab instead of replacing the All notes one.
      return tab.surface === 'allNotes' && tab.filter.kind === 'folder'
        ? `folder:${tab.filter.folder}`
        : `surface:${tab.surface}`
  }
}

const openNoteTabStoredSchema = z.object({
  kind: z.literal('note'),
  path: z.string(),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenNoteTab>

const openChatTabStoredSchema = z.object({
  kind: z.literal('chat'),
  conversationId: z.string(),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenChatTab>

const openBaseTabStoredSchema = z.object({
  kind: z.literal('base'),
  path: z.string().nullable().catch(null),
  view: z.string().nullable().catch(null),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenBaseTab>

const openCanvasTabStoredSchema = z.object({
  kind: z.literal('canvas'),
  path: z.string().nullable().catch(null),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenCanvasTab>

const openLocalGraphTabStoredSchema = z.object({
  kind: z.literal('localGraph'),
  path: z.string(),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenLocalGraphTab>

const openFileTabStoredSchema = z.object({
  // `html` is how layouts saved before PDFs got pages name the same tab.
  kind: z.enum(['file', 'html']).transform(() => 'file' as const),
  path: z.string(),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenFileTab>

const openLibraryTabStoredSchema = z.object({
  kind: z.literal('library'),
  root: z.string(),
  path: z.string(),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenLibraryTab>

const openDailyTabStoredSchema = z.object({
  kind: z.literal('surface'),
  surface: z.literal('daily'),
  date: z.string().nullable().catch(null),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenDailyTab>

const openAllNotesTabStoredSchema = z.object({
  kind: z.literal('surface'),
  surface: z.literal('allNotes'),
  filter: noteListFilterSchema.catch({ kind: 'all' }),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenAllNotesTab>

const openSearchTabStoredSchema = z.object({
  kind: z.literal('surface'),
  surface: z.literal('search'),
  query: z.string().catch(''),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenSearchTab>

const openStaticSurfaceTabStoredSchema = z.object({
  kind: z.literal('surface'),
  surface: z.enum(['tasks', 'insights', 'memory', 'activity', 'trash', 'graphMap', 'browser']),
  pinned: z.boolean().catch(false),
}) satisfies z.ZodType<OpenStaticSurfaceTab>

/**
 * A tab that shows one page: a note, a chat conversation, or a singleton
 * workspace surface.
 */
const openPageTabSchema: z.ZodType<OpenPageTab> = z.union([
  openNoteTabStoredSchema,
  openChatTabStoredSchema,
  openBaseTabStoredSchema,
  openCanvasTabStoredSchema,
  openLocalGraphTabStoredSchema,
  openFileTabStoredSchema,
  openLibraryTabStoredSchema,
  openDailyTabStoredSchema,
  openAllNotesTabStoredSchema,
  openSearchTabStoredSchema,
  openStaticSurfaceTabStoredSchema,
])

/**
 * The in-app terminal, removed 2026-12. A stored tab for it is dropped on its
 * own (and stops being the active tab), so the rest of the list survives
 * instead of failing to parse.
 */
const RETIRED_SURFACE = 'terminal'

function isRetiredTab(tab: unknown): boolean {
  return typeof tab === 'object' && tab !== null && 'surface' in tab && tab.surface === RETIRED_SURFACE
}

function withoutRetiredTabs(list: unknown): unknown {
  if (typeof list !== 'object' || list === null || !('tabs' in list) || !Array.isArray(list.tabs)) {
    return list
  }
  const tabs: unknown[] = list.tabs
  return {
    ...list,
    tabs: tabs.filter((tab) => !isRetiredTab(tab)),
    ...('activeKey' in list && list.activeKey === `surface:${RETIRED_SURFACE}`
      ? { activeKey: null }
      : {}),
  }
}

/** A pane whose stored page is unreadable comes back as a launcher. */
const paneTreeSchema: z.ZodType<PaneTree<OpenPageTab>> = z.lazy(() =>
  z.union([
    z.object({
      kind: z.literal('pane'),
      id: z.string().min(1),
      page: z.preprocess((page) => (isRetiredTab(page) ? null : page), openPageTabSchema.nullable()).catch(null),
    }),
    z
      .object({
        kind: z.literal('split'),
        id: z.string().min(1),
        axis: z.enum(['row', 'column']),
        children: z.array(paneTreeSchema).min(1),
        sizes: z.array(z.number()).catch([]),
      })
      .transform((split) => ({
        ...split,
        sizes: normalizeSizes(
          split.sizes.length === split.children.length ? split.sizes : split.children.map(() => 1),
        ),
      })),
  ]),
)

const openSplitTabStoredSchema: z.ZodType<OpenSplitTab> = z.object({
  kind: z.literal('split'),
  id: z.string().min(1),
  tree: paneTreeSchema,
  activePane: z.string().catch(''),
  pinned: z.boolean().catch(false),
})

/**
 * A split that lost all but one pane reads back as that pane's page (or not
 * at all when it was a launcher), so the list never holds a one-page split.
 */
function settleSplit(tab: OpenTab): OpenTab | null {
  if (tab.kind !== 'split') {
    return tab
  }
  const leaves = paneLeaves(tab.tree)
  if (leaves.length > 1) {
    return leaves.some((leaf) => leaf.id === tab.activePane)
      ? tab
      : { ...tab, activePane: leaves[0]!.id }
  }
  const page = leaves[0]?.page ?? null
  return page === null ? null : { ...page, pinned: tab.pinned }
}

/** Before split tabs, a layout was columns of panes, each with its own strip. */
const legacyColumnsSchema = z.array(
  z.object({
    id: z.string().min(1),
    panes: z.array(
      z.preprocess(
        withoutRetiredTabs,
        z.object({
          id: z.string().min(1),
          tabs: z.array(openPageTabSchema).catch([]),
          activeKey: z.string().nullable().catch(null),
        }),
      ),
    ),
  }),
)

/**
 * A columns layout reads as one tab list: the first pane's strip, and when
 * there were more panes, one split tab of every pane's active page standing
 * where the first pane's active tab stood.
 */
function fromLegacyColumns(columns: z.infer<typeof legacyColumnsSchema>): WorkspaceTabs {
  const kept = columns.filter((column) => column.panes.length > 0)
  const first = kept[0]?.panes[0]
  if (first === undefined) {
    return { tabs: [], activeKey: null }
  }
  const activePage = (pane: { tabs: OpenPageTab[]; activeKey: string | null }): OpenPageTab | null =>
    pane.tabs.find((tab) => openTabKey(tab) === pane.activeKey) ?? null
  if (kept.flatMap((column) => column.panes).length < 2) {
    return { tabs: first.tabs, activeKey: first.activeKey }
  }
  const leaf = (pane: { id: string; tabs: OpenPageTab[]; activeKey: string | null }): PaneTree<OpenPageTab> => {
    const page = activePage(pane)
    return { kind: 'pane', id: pane.id, page: page === null ? null : { ...page, pinned: false } }
  }
  const columnTrees = kept.map(
    (column): PaneTree<OpenPageTab> =>
      column.panes.length === 1
        ? leaf(column.panes[0]!)
        : {
            kind: 'split',
            id: `split-${column.id}`,
            axis: 'column',
            children: column.panes.map(leaf),
            sizes: normalizeSizes(column.panes.map(() => 1)),
          },
  )
  const tree: PaneTree<OpenPageTab> =
    columnTrees.length === 1
      ? columnTrees[0]!
      : { kind: 'split', id: 'split-root', axis: 'row', children: columnTrees, sizes: normalizeSizes(columnTrees.map(() => 1)) }
  const split: OpenSplitTab = { kind: 'split', id: 'restored', tree, activePane: first.id, pinned: false }
  const inSplit = new Set(
    paneLeaves(tree).flatMap((entry) => (entry.page === null ? [] : [openTabKey(entry.page)])),
  )
  const firstActive = first.activeKey
  const tabs: OpenTab[] = []
  let placed = false
  for (const tab of first.tabs) {
    const key = openTabKey(tab)
    if (key === firstActive && !placed) {
      tabs.push(split)
      placed = true
    } else if (!inSplit.has(key)) {
      tabs.push(tab)
    }
  }
  if (!placed) {
    tabs.push(split)
  }
  return { tabs, activeKey: openTabKey(split) }
}

const workspaceTabsSchema: z.ZodType<WorkspaceTabs> = z.union([
  legacyColumnsSchema.transform(fromLegacyColumns),
  z.preprocess(
    withoutRetiredTabs,
    z
      .object({
        tabs: z.array(z.union([openPageTabSchema, openSplitTabStoredSchema])).catch([]),
        activeKey: z.string().nullable().catch(null),
      })
      .transform(({ tabs, activeKey }) => {
        let active = activeKey
        const settledTabs = tabs.flatMap((tab) => {
          const settled = settleSplit(tab)
          if (settled !== tab && openTabKey(tab) === activeKey) {
            active = settled === null ? null : openTabKey(settled)
          }
          return settled === null ? [] : [settled]
        })
        return { tabs: settledTabs, activeKey: active }
      }),
  ),
])

/**
 * Per graph root, the workspace's tabs. A malformed graph entry drops that
 * graph's tabs, and a malformed document degrades to no stored layouts.
 * Layouts written before split tabs (columns of panes) are read through
 * {@link fromLegacyColumns}.
 */
export const workspaceLayoutSchema = z
  .record(z.string(), workspaceTabsSchema.catch({ tabs: [], activeKey: null }))
  .catch({})

/** Every graph's stored tabs, keyed by graph root. */
export type WorkspaceLayout = z.infer<typeof workspaceLayoutSchema>

/** Commands that return `()` from Rust serialize as `null` over IPC. */
const voidSchema = z.null()

/** Load the persisted layouts; a fresh install comes back as `{}`. */
export async function loadWorkspaceLayout(): Promise<WorkspaceLayout> {
  return await call('workspace_layout_load', {}, workspaceLayoutSchema)
}

/** Atomically replace the persisted layouts (every graph's, in one document). */
export async function saveWorkspaceLayout(layout: WorkspaceLayout): Promise<void> {
  await call('workspace_layout_save', { layout }, voidSchema)
}

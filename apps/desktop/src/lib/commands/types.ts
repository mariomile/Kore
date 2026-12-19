import type { PaneDirection, PaneSide } from '@kore/core'
import type { Route } from '@/routing/route'
import type { NavigateOptions } from '@/routing/router'

/**
 * The typed command contract (Plan 08): one registry powers the ⌘K palette,
 * the app-scope keybindings, and — later — deep links and the CLI (Plan 14).
 * Commands receive their capabilities through {@link CommandContext} rather
 * than importing app state, so the registry stays testable and host-agnostic.
 */

export interface CommandContext {
  navigate: (route: Route, options?: NavigateOptions) => void
  /** The current route, read at run time. */
  route: () => Route
  /**
   * The note file note-scoped commands (pin, private, publish) act on, or null
   * for screens that edit no note. Usually the routed note, but in the daily
   * stream it's the **focused** day — the same note the context sidebar
   * describes — so a command and the sidebar never target different days.
   */
  notePath: () => string | null
  back: () => void
  forward: () => void
  /** Undo the focused editor or native editable control. */
  undo: () => void
  /** Redo the focused editor or native editable control. */
  redo: () => void
  /** Discard the current view's saved scroll offsets so it re-anchors when revisited. */
  clearScrollState: () => void
  toggleTheme: () => void
  /** Collapse/expand the left (workspace) sidebar. */
  toggleSidebar: () => void
  /** Collapse/expand the right (context) rail. */
  toggleContextSidebar: () => void
  /** Enter or leave focus mode (chrome hidden, the written block lit). */
  toggleFocusMode: () => void
  /** Start a fresh chat conversation and return its id. */
  newChat: () => string
  /** Open Find for the note currently targeted by {@link notePath}. */
  openNoteFind: () => void
  /** Advance the active or most recently closed note Find query. */
  findNextInNote: () => void
  /** Move backward through the active or most recently closed Find query. */
  findPreviousInNote: () => void
  /** Switch to a recent graph by zero-based position in the graph switcher. */
  switchGraph: (index: number) => void
  /** Start an audio memo, or stop-and-save the one recording. */
  toggleAudioMemo: () => void
  /**
   * The open **index session** generation (`index_open`), or null when none —
   * what index/embedding commands echo. File writes (`note_write`) take
   * `graph.generation` instead; no current command needs that one.
   */
  generation: () => number | null
  /** Absolute root of the open graph, or null when none is open. */
  graphRoot: () => string | null
  /** Open the ⌘K palette (optionally pre-filled). */
  openPalette: (query?: string) => void
  /** Open the ⌘/ shortcuts cheat-sheet. */
  openShortcuts: () => void
  /** Open the vault-wide Replace dialog, optionally pre-filled with a needle. */
  openVaultReplace: (seed?: string) => void
  /** Open the "Insert template…" picker (inserts into {@link notePath}'s editor). */
  openTemplatePicker: () => void
  /** Open the "New template" name dialog. */
  openTemplateCreate: () => void
  /**
   * Persist the semantic-search opt-in (`semanticSearchEnabled`).
   * EmbeddingsSync reacts to the setting by loading — first time:
   * downloading — the model, so flipping the flag is the whole command.
   */
  enableSemanticSearch: () => void
  /**
   * Open the chat with a "Summarize [[note]]" draft for the focused note —
   * prefilled, never auto-sent, so a BYOK call only happens on the user's
   * Enter. A private note is a no-op (the hard block applies before the
   * prompt is even drafted).
   */
  summarizeNote: () => void
  /** Cycle workspace tabs forward, wrapping. */
  nextTab: () => void
  /** Cycle workspace tabs backward. */
  previousTab: () => void
  /** Close the active workspace tab. */
  closeActiveTab: () => void
  /** Close the active pane (never the last one). */
  closePane: () => void
  /** Move focus to the adjacent pane in the given direction. */
  focusPane: (target: PaneDirection) => void
  /** Open an empty pane (the launcher) beside the active one. */
  splitPane: (side: PaneSide) => void
  /** Enlarge the active split pane to fill its tab, or bring the split back. */
  zoomPane: () => void
}

export interface AppCommand {
  /** Stable id — the deep-link/CLI name (e.g. `nav.today`). */
  id: string
  /** Palette display title. */
  title: string
  /** Extra match terms for palette filtering. */
  keywords?: string[]
  /** Keymap-registry binding (app scope), e.g. `Mod-d`. */
  keybinding?: string
  run: (context: CommandContext) => void | Promise<void>
}

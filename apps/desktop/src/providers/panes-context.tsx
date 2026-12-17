import { createContext, use, type ReactElement, type ReactNode } from 'react'
import type { OpenPageTab, OpenSplitTab, PaneDirection, PaneSide } from '@kore/core'
import { createValueStore, type ValueStore } from '@/lib/value-store'
import type { NoteFindActions } from '@/providers/note-find-provider'
import type { Route } from '@/routing/route'
import { createRouterStore, type RouterStore } from '@/routing/router-store'

/**
 * The pane model's contract and the hooks that read it. `PanesProvider`
 * (panes-provider.tsx) implements it; everything else only reads it here.
 */

export const MAIN_PANE_ID = 'main'

export interface WorkspacePaneHandle {
  readonly id: string
  readonly router: RouterStore
  readonly focusedDaily: ValueStore<string | null>
}

/** A pane's live stores, starting at `route` (today when undefined). */
export function createPaneHandle(id: string, route: Route | undefined): WorkspacePaneHandle {
  return {
    id,
    router: createRouterStore(route),
    focusedDaily: createValueStore<string | null>(null),
  }
}

/** Where a dragged page lands on a pane: shown in it, or a new pane on that side. */
export type PaneDropZone = 'center' | PaneSide

export interface PanesValue {
  /** The pane that shows the window's active tab; hidden while a split is on screen. */
  readonly main: WorkspacePaneHandle
  /** The split tab on screen, or null while the main pane shows one page. */
  readonly split: OpenSplitTab | null
  /** The split pane enlarged to fill its tab (`⌥⌘↩`), or null. */
  readonly zoomed: string | null
  /** The pane the chrome follows: the focused split pane, else the main one. */
  readonly activePane: WorkspacePaneHandle
  /** The live stores of a split pane (created on first use). */
  paneHandle(id: string): WorkspacePaneHandle
  setActivePane(id: string): void
  /**
   * Show `route` beside `from`, on `placement` (right by default): in the
   * pane already there, else in a new one. From the main pane, its page and
   * the new one become a split tab. A page another pane already shows is
   * focused there instead.
   */
  openInPane(route: Route, options: { from: string; placement?: PaneSide }): void
  /** Open an empty pane (the launcher) on `side` of `id`. */
  splitPane(id: string, side: PaneSide): void
  /**
   * Drop a page on a pane (`nodeId`: a pane id, the main pane, or a split's
   * root to run along its whole edge): `center` shows it there, a side opens
   * a new pane for it.
   */
  dropPage(page: OpenPageTab, target: { nodeId: string; zone: PaneDropZone }): void
  /**
   * Record what a split pane shows, as it arrives: the page its route opens
   * (a chat names its conversation, which only the chat session knows), or
   * null for the launcher.
   */
  recordPanePage(paneId: string, route: Route, page: OpenPageTab | null): void
  /** Close a split pane; the last two settle back into one page tab. */
  closePane(id: string): void
  toggleZoom(id: string): void
  swapPane(id: string): void
  movePaneToTab(id: string): void
  resizeSplit(nodeId: string, sizes: readonly number[]): void
  equalizeSplit(): void
  focusPane(direction: PaneDirection): void
  /** A pane's Find actions, so window-level ⌘F/⌘G reach the active pane. */
  registerFindActions(id: string, actions: NoteFindActions | null): void
  activeFindActions(): NoteFindActions | null
}

export const PanesContext = createContext<PanesValue | null>(null)
const PaneIdContext = createContext<string | null>(null)

/** The pane model. Use within a PanesProvider. */
export function usePanes(): PanesValue {
  const context = use(PanesContext)
  if (!context) {
    throw new Error('usePanes must be used within a PanesProvider')
  }
  return context
}

/** The pane model when one is mounted, else null (mobile, the note window). */
export function useOptionalPanes(): PanesValue | null {
  return use(PanesContext)
}

/** The id of the enclosing pane, or null outside any `PaneScope`. */
export function useScopedPaneId(): string | null {
  return use(PaneIdContext)
}

/** Mark a subtree as rendering inside one pane. */
export function PaneScope({ id, children }: { id: string; children: ReactNode }): ReactElement {
  return <PaneIdContext value={id}>{children}</PaneIdContext>
}

/** The id of the enclosing pane, or the active pane's id outside any pane. */
export function usePaneId(): string {
  const scoped = useScopedPaneId()
  const panes = use(PanesContext)
  return scoped ?? panes?.activePane.id ?? MAIN_PANE_ID
}

/**
 * Whether the enclosing pane is the one the chrome follows. True wherever no
 * pane model is mounted (mobile, the note window). Routed views read it to
 * decide whether an arrival may take the caret: a pane the user is not in must
 * never pull focus out of the pane they are in.
 */
export function usePaneIsActive(): boolean {
  const panes = use(PanesContext)
  const paneId = usePaneId()
  return panes === null || panes.activePane.id === paneId
}

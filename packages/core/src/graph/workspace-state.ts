import { openTabKey, type OpenPageTab, type OpenTab, type WorkspaceTabs } from '../workspace/layout'
import { paneLeaves } from '../workspace/pane-tree'
import { dailyPath } from './paths'
import { writeWorkspaceState } from './commands'

/**
 * What the app tells external agents (via `.kore/workspace.json`, read by
 * the `kore` CLI) about the main window: which notes are open and which one
 * the user is looking at. Paths are graph-relative.
 */
export interface WorkspaceNotes {
  activeNote: string | null
  openNotes: string[]
}

const DEBOUNCE_MS = 500

/** The note a page shows, or null for browser, graph, settings, tag pages… */
function noteOfPage(page: OpenPageTab, today: string): string | null {
  if (page.kind === 'note') {
    return page.path
  }
  if (page.kind === 'surface' && page.surface === 'daily') {
    return dailyPath(page.date ?? today)
  }
  return null
}

/** The pages a tab shows: itself, or every page of a split. */
function pagesOf(tab: OpenTab): OpenPageTab[] {
  return tab.kind === 'split'
    ? paneLeaves(tab.tree).flatMap((leaf) => (leaf.page === null ? [] : [leaf.page]))
    : [tab]
}

/**
 * Note tabs in tab order (pinned first), split pages included, deduped, plus
 * the note on screen: the active tab's, or the focused pane's in a split.
 */
export function workspaceNotes(workspace: WorkspaceTabs, today: string): WorkspaceNotes {
  const open = new Set<string>()
  const strip = [
    ...workspace.tabs.filter((tab) => tab.pinned),
    ...workspace.tabs.filter((tab) => !tab.pinned),
  ]
  for (const tab of strip) {
    for (const page of pagesOf(tab)) {
      const path = noteOfPage(page, today)
      if (path !== null) {
        open.add(path)
      }
    }
  }
  const active = workspace.tabs.find((tab) => openTabKey(tab) === workspace.activeKey)
  const shown =
    active === undefined
      ? null
      : active.kind === 'split'
        ? (paneLeaves(active.tree).find((leaf) => leaf.id === active.activePane)?.page ?? null)
        : active
  return { activeNote: shown === null ? null : noteOfPage(shown, today), openNotes: [...open] }
}

export function serializeWorkspaceState(notes: WorkspaceNotes, now: Date): string {
  return JSON.stringify({ version: 1, ...notes, updatedAt: now.toISOString() })
}

/**
 * Debounced writer for the workspace state. Unchanged snapshots are dropped,
 * and a write failure is ignored: the file is a best-effort courtesy to
 * external agents and must never disturb the editor.
 */
export function createWorkspaceStatePublisher(generation: number): {
  publish: (notes: WorkspaceNotes) => void
  cancel: () => void
} {
  let timer: ReturnType<typeof setTimeout> | null = null
  let lastKey: string | null = null

  return {
    publish(notes) {
      const key = JSON.stringify(notes)
      if (key === lastKey) {
        return
      }
      lastKey = key
      if (timer !== null) {
        clearTimeout(timer)
      }
      timer = setTimeout(() => {
        timer = null
        writeWorkspaceState(serializeWorkspaceState(notes, new Date()), generation).catch(() => {
          lastKey = null
        })
      }, DEBOUNCE_MS)
    },
    cancel() {
      if (timer !== null) {
        clearTimeout(timer)
        timer = null
      }
    },
  }
}

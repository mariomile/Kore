import {
  openTabKey,
  type OpenPageTab,
  type OpenSplitTab,
  type OpenTab,
  type WorkspaceTabs,
} from './layout'
import {
  equalizePaneSplits,
  findPaneLeaf,
  neighbourPane,
  paneLeaves,
  removePaneLeaf,
  resizePaneSplit,
  setPanePage,
  splitPaneLeaf,
  swapPaneLeaves,
  swapPartner,
  type PaneLeaf,
  type PaneSide,
} from './pane-tree'

/**
 * The workspace's tab list with split tabs in it (Mario, 2026-12-17: "lo
 * split è una tab"), as pure operations: each returns a new list and leaves
 * the input alone, or returns the input itself when nothing changes. Two
 * rules hold after every one of them, so no caller has to restore them:
 *
 * - A page is in one place only: a pane that starts showing a page takes it
 *   out of the list, where it was a tab of its own.
 * - A split always has two panes or more: one left with a single pane reads
 *   back as that pane's page (or goes, when that pane was still empty).
 */

/** New ids for what an operation creates: the pane, and the split node around it. */
export interface NewPaneIds {
  readonly pane: string
  readonly node: string
}

/** A split that lost all but one pane, as the tab it becomes (null: nothing left). */
export function settleSplitTab(tab: OpenSplitTab): OpenTab | null {
  const leaves = paneLeaves(tab.tree)
  if (leaves.length > 1) {
    return leaves.some((leaf) => leaf.id === tab.activePane)
      ? tab
      : { ...tab, activePane: leaves[0]!.id }
  }
  const page = leaves[0]?.page ?? null
  return page === null ? null : { ...page, pinned: tab.pinned }
}

export function findSplitTab(workspace: WorkspaceTabs, id: string): OpenSplitTab | null {
  return (
    workspace.tabs.find((tab): tab is OpenSplitTab => tab.kind === 'split' && tab.id === id) ?? null
  )
}

/** The split pane showing the page keyed `pageKey`, or null when no split holds it. */
export function splitPaneHolding(
  workspace: WorkspaceTabs,
  pageKey: string,
): { readonly split: OpenSplitTab; readonly pane: string } | null {
  for (const tab of workspace.tabs) {
    if (tab.kind !== 'split') {
      continue
    }
    const leaf = paneLeaves(tab.tree).find(
      (entry) => entry.page !== null && openTabKey(entry.page) === pageKey,
    )
    if (leaf !== undefined) {
      return { split: tab, pane: leaf.id }
    }
  }
  return null
}

/** The page tabs a split shows, in reading order. */
export function splitPages(tab: OpenSplitTab): OpenPageTab[] {
  return paneLeaves(tab.tree).flatMap((leaf) => (leaf.page === null ? [] : [leaf.page]))
}

/**
 * Put `next` where the tab keyed `key` stands (`null` drops it). The active
 * key follows the replaced tab.
 */
function replaceTab(workspace: WorkspaceTabs, key: string, next: OpenTab | null): WorkspaceTabs {
  const index = workspace.tabs.findIndex((tab) => openTabKey(tab) === key)
  if (index === -1) {
    return workspace
  }
  const tabs = [...workspace.tabs]
  if (next === null) {
    tabs.splice(index, 1)
  } else {
    tabs[index] = next
  }
  const activeKey =
    workspace.activeKey !== key
      ? workspace.activeKey
      : next !== null
        ? openTabKey(next)
        : (() => {
            const neighbour = tabs[index] ?? tabs[index - 1]
            return neighbour === undefined ? null : openTabKey(neighbour)
          })()
  return { tabs, activeKey }
}

/** The page as a pane shows it: pins belong to tabs, not panes. */
function asPanePage(page: OpenPageTab | null): OpenPageTab | null {
  return page === null ? null : { ...page, pinned: false }
}

/** Drop the tab of its own that `page` had, now that a pane shows it. */
function absorb(workspace: WorkspaceTabs, page: OpenPageTab | null): WorkspaceTabs {
  if (page === null) {
    return workspace
  }
  const key = openTabKey(page)
  return workspace.tabs.some((tab) => tab.kind !== 'split' && openTabKey(tab) === key)
    ? replaceTab(workspace, key, null)
    : workspace
}

/** Rewrite one split tab; a result with a single pane settles. */
function changeSplit(
  workspace: WorkspaceTabs,
  splitId: string,
  change: (split: OpenSplitTab) => OpenSplitTab,
): WorkspaceTabs {
  const split = findSplitTab(workspace, splitId)
  if (split === null) {
    return workspace
  }
  const next = change(split)
  if (next === split) {
    return workspace
  }
  return replaceTab(workspace, openTabKey(split), settleSplitTab(next))
}

/**
 * Turn the page tab keyed `pageKey` into a split of itself and `page` (null:
 * a pane still to be filled), with the new pane on `side`. The split stands
 * where the tab stood, keeps its pin, and becomes the active tab.
 */
export function splitPageTab(
  workspace: WorkspaceTabs,
  pageKey: string,
  side: PaneSide,
  page: OpenPageTab | null,
  ids: NewPaneIds & { readonly split: string; readonly firstPane: string },
): WorkspaceTabs {
  const tab = workspace.tabs.find(
    (entry) => entry.kind !== 'split' && openTabKey(entry) === pageKey,
  )
  if (
    tab === undefined ||
    tab.kind === 'split' ||
    (page !== null && openTabKey(page) === pageKey)
  ) {
    return workspace
  }
  const first: PaneLeaf<OpenPageTab> = { kind: 'pane', id: ids.firstPane, page: asPanePage(tab) }
  const added: PaneLeaf<OpenPageTab> = { kind: 'pane', id: ids.pane, page: asPanePage(page) }
  const split: OpenSplitTab = {
    kind: 'split',
    id: ids.split,
    tree: splitPaneLeaf(first, first.id, side, added, ids.node),
    activePane: added.id,
    pinned: tab.pinned,
  }
  const replaced = replaceTab(absorb(workspace, page), pageKey, split)
  return { ...replaced, activeKey: openTabKey(split) }
}

/**
 * Add a pane showing `page` on `side` of the node `targetId` of a split (a
 * pane, or the split's root to run along its whole edge). The new pane takes
 * the focus.
 */
export function splitSplitPane(
  workspace: WorkspaceTabs,
  splitId: string,
  targetId: string,
  side: PaneSide,
  page: OpenPageTab | null,
  ids: NewPaneIds,
): WorkspaceTabs {
  const added: PaneLeaf<OpenPageTab> = { kind: 'pane', id: ids.pane, page: asPanePage(page) }
  return changeSplit(absorb(workspace, page), splitId, (split) => {
    const tree = splitPaneLeaf(split.tree, targetId, side, added, ids.node)
    return tree === split.tree ? split : { ...split, tree, activePane: added.id }
  })
}

/** What a split pane shows now; the page leaves the list if it was a tab there. */
export function setSplitPanePage(
  workspace: WorkspaceTabs,
  splitId: string,
  paneId: string,
  page: OpenPageTab | null,
): WorkspaceTabs {
  const split = findSplitTab(workspace, splitId)
  const leaf = split === null ? null : findPaneLeaf(split.tree, paneId)
  if (split === null || leaf === null) {
    return workspace
  }
  const next = asPanePage(page)
  const same =
    leaf.page === null || next === null
      ? leaf.page === next
      : openTabKey(leaf.page) === openTabKey(next) &&
        JSON.stringify(leaf.page) === JSON.stringify(next)
  if (same) {
    return workspace
  }
  return changeSplit(absorb(workspace, next), splitId, (current) => ({
    ...current,
    tree: setPanePage(current.tree, paneId, next),
  }))
}

/** The pane a split comes back to. */
export function focusSplitPane(
  workspace: WorkspaceTabs,
  splitId: string,
  paneId: string,
): WorkspaceTabs {
  return changeSplit(workspace, splitId, (split) =>
    split.activePane === paneId || findPaneLeaf(split.tree, paneId) === null
      ? split
      : { ...split, activePane: paneId },
  )
}

/** The pane a closing one hands the focus to: beside it, else above or below it. */
function paneAfterClose(split: OpenSplitTab, paneId: string): string | null {
  for (const direction of ['right', 'left', 'down', 'up'] as const) {
    const next = neighbourPane(split.tree, paneId, direction)
    if (next !== null) {
      return next
    }
  }
  return null
}

/**
 * Close one pane. Closing the focused pane hands the focus to its neighbour;
 * a split left with one pane becomes that page's tab again.
 */
export function closeSplitPane(
  workspace: WorkspaceTabs,
  splitId: string,
  paneId: string,
): WorkspaceTabs {
  return changeSplit(workspace, splitId, (split) => {
    const tree = removePaneLeaf(split.tree, paneId)
    if (tree === null) {
      return { ...split, tree: { kind: 'pane', id: paneId, page: null } }
    }
    if (tree === split.tree) {
      return split
    }
    const activePane =
      split.activePane !== paneId
        ? split.activePane
        : (paneAfterClose(split, paneId) ?? paneLeaves(tree)[0]!.id)
    return { ...split, tree, activePane }
  })
}

/**
 * Take a pane out of its split into a tab of its own, right after the split,
 * and make it the active tab. A pane still empty just closes.
 */
export function moveSplitPaneToTab(
  workspace: WorkspaceTabs,
  splitId: string,
  paneId: string,
): WorkspaceTabs {
  const split = findSplitTab(workspace, splitId)
  const page = split === null ? null : (findPaneLeaf(split.tree, paneId)?.page ?? null)
  if (split === null || page === null) {
    return split === null ? workspace : closeSplitPane(workspace, splitId, paneId)
  }
  const index = workspace.tabs.indexOf(split)
  const closed = closeSplitPane(workspace, splitId, paneId)
  // The split (or the page it settled into) still stands at `index`, unless
  // it went with its last pane.
  const kept = closed.tabs.length === workspace.tabs.length
  const tabs = [...closed.tabs]
  tabs.splice(kept ? index + 1 : index, 0, page)
  return { tabs, activeKey: openTabKey(page) }
}

/** Trade places with the pane beside. */
export function swapSplitPane(
  workspace: WorkspaceTabs,
  splitId: string,
  paneId: string,
): WorkspaceTabs {
  return changeSplit(workspace, splitId, (split) => {
    const partner = swapPartner(split.tree, paneId)
    return partner === null
      ? split
      : { ...split, tree: swapPaneLeaves(split.tree, paneId, partner) }
  })
}

/** Set the shares of one split node. */
export function resizeSplitNode(
  workspace: WorkspaceTabs,
  splitId: string,
  nodeId: string,
  sizes: readonly number[],
): WorkspaceTabs {
  return changeSplit(workspace, splitId, (split) => {
    const tree = resizePaneSplit(split.tree, nodeId, sizes)
    return tree === split.tree ? split : { ...split, tree }
  })
}

/** Equal shares everywhere in one split tab. */
export function equalizeSplit(workspace: WorkspaceTabs, splitId: string): WorkspaceTabs {
  return changeSplit(workspace, splitId, (split) => {
    const tree = equalizePaneSplits(split.tree)
    return tree === split.tree ? split : { ...split, tree }
  })
}

/**
 * Close every page `gone` matches, wherever it is: its tab of its own, or
 * the split pane showing it (the split settling as `closeSplitPane` does).
 * For pages that stopped existing, such as a deleted note or conversation.
 */
export function closePages(
  workspace: WorkspaceTabs,
  gone: (page: OpenPageTab) => boolean,
): WorkspaceTabs {
  let next = workspace
  for (const tab of workspace.tabs) {
    if (tab.kind !== 'split') {
      if (gone(tab)) {
        next = replaceTab(next, openTabKey(tab), null)
      }
      continue
    }
    for (const leaf of paneLeaves(tab.tree)) {
      if (leaf.page !== null && gone(leaf.page)) {
        next = closeSplitPane(next, tab.id, leaf.id)
      }
    }
  }
  return next
}

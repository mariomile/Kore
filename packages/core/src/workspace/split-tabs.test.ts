import { describe, expect, it } from 'vitest'
import { openTabKey, type OpenPageTab, type OpenSplitTab, type WorkspaceTabs } from './layout'
import { paneLeaves } from './pane-tree'
import {
  closePages,
  closeSplitPane,
  moveSplitPaneToTab,
  setSplitPanePage,
  splitPageTab,
  splitPaneHolding,
  splitSplitPane,
  swapSplitPane,
} from './split-tabs'

const note = (path: string, pinned = false): OpenPageTab => ({ kind: 'note', path, pinned })
const tasks: OpenPageTab = { kind: 'surface', surface: 'tasks', pinned: false }

function splitOf(workspace: WorkspaceTabs): OpenSplitTab {
  const split = workspace.tabs.find((tab) => tab.kind === 'split')
  if (split?.kind !== 'split') {
    throw new Error('no split')
  }
  return split
}

function pages(split: OpenSplitTab): (string | null)[] {
  return paneLeaves(split.tree).map((leaf) => (leaf.page === null ? null : openTabKey(leaf.page)))
}

const start: WorkspaceTabs = {
  tabs: [note('a.md', true), note('b.md'), tasks],
  activeKey: 'note:a.md',
}

const split = splitPageTab(start, 'note:a.md', 'right', note('b.md'), {
  split: 's',
  firstPane: 'p1',
  pane: 'p2',
  node: 'n1',
})

describe('split tabs', () => {
  it('turns a page tab into a split where it stood, taking the other page out of the list', () => {
    expect(split.tabs.map(openTabKey)).toEqual(['split:s', 'surface:tasks'])
    expect(split.activeKey).toBe('split:s')
    const tab = splitOf(split)
    expect(tab.pinned).toBe(true)
    expect(tab.activePane).toBe('p2')
    expect(pages(tab)).toEqual(['note:a.md', 'note:b.md'])
    expect(splitPaneHolding(split, 'note:b.md')?.pane).toBe('p2')
  })

  it('a pane that starts showing a page absorbs its tab', () => {
    const filled = setSplitPanePage(split, 's', 'p2', tasks)
    expect(filled.tabs.map(openTabKey)).toEqual(['split:s'])
    expect(pages(splitOf(filled))).toEqual(['note:a.md', 'surface:tasks'])
    expect(setSplitPanePage(filled, 's', 'p2', tasks)).toBe(filled)
  })

  it('closing down to one pane gives the page its tab back', () => {
    const three = splitSplitPane(split, 's', 'n1', 'bottom', null, { pane: 'p3', node: 'n2' })
    expect(pages(splitOf(three))).toEqual(['note:a.md', 'note:b.md', null])
    expect(splitOf(three).activePane).toBe('p3')
    // The focused pane closes: the focus goes to the pane above it.
    const two = closeSplitPane(three, 's', 'p3')
    expect(['p1', 'p2']).toContain(splitOf(two).activePane)
    const one = closeSplitPane(two, 's', 'p1')
    expect(one.tabs.map(openTabKey)).toEqual(['note:b.md', 'surface:tasks'])
    expect(one.activeKey).toBe('note:b.md')
    // A split's pin stays with the page it settles into.
    expect(one.tabs[0]?.pinned).toBe(true)
  })

  it('closes a gone page in its own tab and in a split pane', () => {
    const three = splitSplitPane(split, 's', 'p2', 'bottom', note('c.md'), {
      pane: 'p3',
      node: 'n2',
    })
    const gone = (path: string) => (page: OpenPageTab) => page.kind === 'note' && page.path === path
    const paneClosed = closePages(three, gone('c.md'))
    expect(pages(splitOf(paneClosed))).toEqual(['note:a.md', 'note:b.md'])
    // The split down to one pane settles into that page.
    const settled = closePages(paneClosed, gone('b.md'))
    expect(settled.tabs.map(openTabKey)).toEqual(['note:a.md', 'surface:tasks'])
    const tabClosed = closePages(settled, (page) => page.kind === 'surface')
    expect(tabClosed.tabs.map(openTabKey)).toEqual(['note:a.md'])
    expect(closePages(tabClosed, gone('nope.md'))).toBe(tabClosed)
  })

  it('moves a pane out into its own tab after the split', () => {
    const three = splitSplitPane(split, 's', 'p2', 'bottom', tasks, { pane: 'p3', node: 'n2' })
    const moved = moveSplitPaneToTab(three, 's', 'p3')
    expect(moved.tabs.map(openTabKey)).toEqual(['split:s', 'surface:tasks'])
    expect(moved.activeKey).toBe('surface:tasks')
    const last = moveSplitPaneToTab(moved, 's', 'p2')
    expect(last.tabs.map(openTabKey)).toEqual(['note:a.md', 'note:b.md', 'surface:tasks'])
  })

  it('swaps a pane with the one beside it', () => {
    expect(pages(splitOf(swapSplitPane(split, 's', 'p1')))).toEqual(['note:b.md', 'note:a.md'])
  })
})

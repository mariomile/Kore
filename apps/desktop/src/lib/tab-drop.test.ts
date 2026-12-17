import { describe, expect, it } from 'vitest'
import type { OpenPageTab, OpenTab } from '@kore/core'
import {
  draggedTab,
  dropTab,
  resolveTabDrop,
  zoneDropId,
  type TabDragData,
  type TabDrop,
  type TabDropPanes,
  type ZoneDropData,
} from '@/lib/tab-drop'

/**
 * The pure half of dragging a tab between panes: what a drag-end event means.
 * The wiring (which `DndContext`, which droppable) is the components' job;
 * everything decided here is decided from the two payloads alone.
 */

const alpha: OpenPageTab = { kind: 'note', path: 'notes/alpha.md', pinned: false }
const beta: OpenPageTab = { kind: 'note', path: 'notes/beta.md', pinned: false }

/** The same shape dnd-kit hands to `onDragEnd`: a ref around the payload. */
function held(data: unknown): { data: { current: unknown } } {
  return { data: { current: data } }
}

function tabData(paneId: string, tab: OpenTab): TabDragData {
  return { kind: 'tab', paneId, tab }
}

describe('zoneDropId', () => {
  it('names a node zone', () => {
    expect(zoneDropId('main', 'right')).toBe('zone:main:right')
  })
})

describe('resolveTabDrop', () => {
  it('reorders when the tab lands on another tab of the same list', () => {
    expect(resolveTabDrop(held(tabData('main', alpha)), held(tabData('main', beta)))).toEqual({
      kind: 'reorder',
      paneId: 'main',
      tab: alpha,
      target: beta,
    })
  })

  it('ignores a tab dropped on itself', () => {
    expect(resolveTabDrop(held(tabData('main', alpha)), held(tabData('main', alpha)))).toBeNull()
  })

  it('ignores a tab dropped on a tab of another list', () => {
    expect(resolveTabDrop(held(tabData('main', alpha)), held(tabData('sidebar', beta)))).toBeNull()
  })

  it('opens the page beside the node whose edge it landed on', () => {
    const zone: ZoneDropData = { kind: 'zone', nodeId: 'leaf-2', zone: 'right' }
    expect(resolveTabDrop(held(tabData('main', alpha)), held(zone))).toEqual({
      kind: 'move',
      tab: alpha,
      to: { nodeId: 'leaf-2', zone: 'right' },
    })
  })

  it('takes a split root edge as a whole-split edge', () => {
    const zone: ZoneDropData = { kind: 'zone', nodeId: 'n1', zone: 'bottom' }
    expect(resolveTabDrop(held(tabData('sidebar', alpha)), held(zone))).toEqual({
      kind: 'move',
      tab: alpha,
      to: { nodeId: 'n1', zone: 'bottom' },
    })
  })

  it('shows the page in a pane on its centre', () => {
    const zone: ZoneDropData = { kind: 'zone', nodeId: 'leaf-2', zone: 'center' }
    expect(resolveTabDrop(held(tabData('main', alpha)), held(zone))).toEqual({
      kind: 'move',
      tab: alpha,
      to: { nodeId: 'leaf-2', zone: 'center' },
    })
  })

  it('never puts a split tab inside a pane', () => {
    const split: OpenTab = {
      kind: 'split',
      id: 's',
      tree: { kind: 'pane', id: 'a', page: alpha },
      activePane: 'a',
      pinned: false,
    }
    const zone: ZoneDropData = { kind: 'zone', nodeId: 'main', zone: 'right' }
    expect(resolveTabDrop(held(tabData('main', split)), held(zone))).toBeNull()
  })

  it('ignores a drag that ended over nothing', () => {
    expect(resolveTabDrop(held(tabData('main', alpha)), null)).toBeNull()
  })

  it('ignores malformed payloads on either side', () => {
    expect(
      resolveTabDrop(held({ kind: 'tab', paneId: 'main' }), held(tabData('main', beta))),
    ).toBeNull()
    expect(
      resolveTabDrop(held(tabData('main', alpha)), held({ kind: 'zone', nodeId: 'p' })),
    ).toBeNull()
    expect(
      resolveTabDrop(
        held(tabData('main', alpha)),
        held({ kind: 'zone', nodeId: 'p', zone: 'below' }),
      ),
    ).toBeNull()
    expect(resolveTabDrop(held(undefined), held(tabData('main', beta)))).toBeNull()
    expect(resolveTabDrop(held(tabData('main', alpha)), held('sidebar-item'))).toBeNull()
  })

  it('ignores a tab payload whose kind is not one of ours', () => {
    expect(
      resolveTabDrop(
        held({ kind: 'tab', paneId: 'main', tab: { kind: 'sidebar-shelf', path: 'notes/a.md' } }),
        held(tabData('main', beta)),
      ),
    ).toBeNull()
  })

  it('ignores a tab payload whose tab is not a tab', () => {
    expect(
      resolveTabDrop(
        held({ kind: 'tab', paneId: 'main', tab: 'notes/alpha.md' }),
        held(tabData('main', beta)),
      ),
    ).toBeNull()
  })
})

describe('draggedTab', () => {
  it('reads the tab a drag carries, and nothing else', () => {
    expect(draggedTab(held(tabData('sidebar', alpha)))).toEqual(alpha)
    expect(draggedTab(held('sidebar-item'))).toBeNull()
  })
})

describe('dropTab', () => {
  const chatTab: OpenPageTab = { kind: 'chat', conversationId: 'conversation-2', pinned: false }

  function fakePanes(): { moved: unknown[]; dropPage: TabDropPanes['dropPage'] } {
    const moved: unknown[] = []
    return {
      moved,
      dropPage(page, to) {
        moved.push({ page, to })
      },
    }
  }

  function moveOf(tab: OpenPageTab): TabDrop {
    return { kind: 'move', tab, to: { nodeId: 'leaf-2', zone: 'center' } }
  }

  it('does nothing for a reorder or for no drop at all', () => {
    const panes = fakePanes()
    dropTab(null, { activeConversationId: null, openConversation: undefined }, panes)
    dropTab(
      { kind: 'reorder', paneId: 'main', tab: alpha, target: beta },
      { activeConversationId: null, openConversation: undefined },
      panes,
    )
    expect(panes.moved).toEqual([])
  })

  it('drops a note page straight away', () => {
    const panes = fakePanes()
    dropTab(moveOf(alpha), { activeConversationId: null, openConversation: undefined }, panes)
    expect(panes.moved).toEqual([{ page: alpha, to: { nodeId: 'leaf-2', zone: 'center' } }])
  })

  it('opens the conversation before dropping a chat that is not the active one', async () => {
    const panes = fakePanes()
    const opened: string[] = []
    dropTab(
      moveOf(chatTab),
      {
        activeConversationId: 'conversation-1',
        openConversation: (id) => {
          opened.push(id)
          return Promise.resolve()
        },
      },
      panes,
    )
    expect(opened).toEqual(['conversation-2'])
    // The drop waits for the session switch: the target pane navigates to
    // `{ kind: 'chat' }`, which names no conversation of its own.
    expect(panes.moved).toEqual([])
    await Promise.resolve()
    expect(panes.moved).toEqual([{ page: chatTab, to: { nodeId: 'leaf-2', zone: 'center' } }])
  })

  it('drops a chat of the active conversation without reopening it', () => {
    const panes = fakePanes()
    dropTab(
      moveOf(chatTab),
      {
        activeConversationId: 'conversation-2',
        openConversation: () => Promise.reject(new Error('must not reopen')),
      },
      panes,
    )
    expect(panes.moved).toHaveLength(1)
  })

  it('drops a chat when no chat session is mounted', () => {
    const panes = fakePanes()
    dropTab(moveOf(chatTab), { activeConversationId: null, openConversation: undefined }, panes)
    expect(panes.moved).toHaveLength(1)
  })
})

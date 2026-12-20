import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '../ipc/bridge'
import type { WorkspaceTabs } from '../workspace/layout'
import { createWorkspaceStatePublisher, workspaceNotes } from './workspace-state'

const workspace: WorkspaceTabs = {
  activeKey: 'split:s1',
  tabs: [
    { kind: 'surface', surface: 'daily', date: null, pinned: true },
    {
      kind: 'split',
      id: 's1',
      activePane: 'left',
      pinned: false,
      tree: {
        kind: 'split',
        id: 'row',
        axis: 'row',
        sizes: [0.5, 0.5],
        children: [
          { kind: 'pane', id: 'left', page: { kind: 'note', path: 'notes/Foo.md', pinned: false } },
          {
            kind: 'pane',
            id: 'right',
            page: { kind: 'chat', conversationId: 'c1', pinned: false },
          },
        ],
      },
    },
    { kind: 'note', path: 'notes/Bar.md', pinned: false },
  ],
}

describe('workspace state', () => {
  beforeEach(() => {
    vi.useFakeTimers()
  })
  afterEach(() => {
    vi.useRealTimers()
    setBridge(null)
  })

  it('lists note tabs in strip order with split pages, and the focused pane note', () => {
    expect(workspaceNotes(workspace, '2026-11-05')).toEqual({
      activeNote: 'notes/Foo.md',
      openNotes: ['daily/2026-11-05.md', 'notes/Foo.md', 'notes/Bar.md'],
    })
    const chatFocused: WorkspaceTabs = {
      ...workspace,
      tabs: workspace.tabs.map((tab) =>
        tab.kind === 'split' ? { ...tab, activePane: 'right' } : tab,
      ),
    }
    expect(workspaceNotes(chatFocused, '2026-11-05').activeNote).toBeNull()
  })

  it('debounces writes and skips unchanged snapshots', async () => {
    const invoke = vi.fn(async () => null)
    setBridge({ invoke, listen: async () => () => {} })
    const publisher = createWorkspaceStatePublisher(3)
    publisher.publish({ activeNote: null, openNotes: [] })
    publisher.publish({ activeNote: 'notes/A.md', openNotes: ['notes/A.md'] })
    publisher.publish({ activeNote: 'notes/A.md', openNotes: ['notes/A.md'] })
    await vi.advanceTimersByTimeAsync(600)
    expect(invoke).toHaveBeenCalledTimes(1)
    const [command, args] = invoke.mock.calls[0] as unknown as [
      string,
      { contents: string; generation: number },
    ]
    expect(command).toBe('workspace_state_write')
    expect(args.generation).toBe(3)
    expect(JSON.parse(args.contents)).toMatchObject({
      version: 1,
      activeNote: 'notes/A.md',
      openNotes: ['notes/A.md'],
    })
  })
})

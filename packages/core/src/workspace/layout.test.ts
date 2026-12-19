import { describe, expect, it } from 'vitest'
import { workspaceLayoutSchema } from './layout'

function legacy(panes: unknown[][]): unknown {
  return panes.map((column, index) => ({ id: `c${index}`, panes: column }))
}

describe('workspaceLayoutSchema', () => {
  it('reads a one-pane columns layout as its tab list, dropping a malformed graph', () => {
    const tabs = [
      { kind: 'surface', surface: 'daily', date: null, pinned: false },
      { kind: 'note', path: 'notes/alpha.md', pinned: true },
      { kind: 'chat', conversationId: 'conversation-1', pinned: false },
      { kind: 'surface', surface: 'allNotes', filter: { kind: 'tag', tag: 'book' }, pinned: false },
      { kind: 'surface', surface: 'search', query: 'alpha', pinned: false },
      { kind: 'localGraph', path: 'notes/alpha.md', pinned: false },
    ]
    expect(
      workspaceLayoutSchema.parse({
        '/g': legacy([[{ id: 'main', activeKey: 'note:notes/alpha.md', tabs }]]),
        '/broken': legacy([
          [{ id: 'main', activeKey: null, tabs: [{ kind: 'chat', pinned: false }] }],
        ]),
      }),
    ).toEqual({
      '/g': { tabs, activeKey: 'note:notes/alpha.md' },
      '/broken': { tabs: [], activeKey: null },
    })
  })

  it('drops a stored terminal tab on its own and keeps the rest of the list', () => {
    expect(
      workspaceLayoutSchema.parse({
        '/g': {
          activeKey: 'surface:terminal',
          tabs: [
            { kind: 'note', path: 'notes/a.md', pinned: false },
            { kind: 'surface', surface: 'terminal', pinned: true },
          ],
        },
      }),
    ).toEqual({
      '/g': { activeKey: null, tabs: [{ kind: 'note', path: 'notes/a.md', pinned: false }] },
    })
  })

  it('turns the panes of a columns layout into one split tab of their pages', () => {
    const parsed = workspaceLayoutSchema.parse({
      '/g': legacy([
        [
          {
            id: 'main',
            activeKey: 'note:notes/a.md',
            tabs: [
              { kind: 'surface', surface: 'tasks', pinned: false },
              { kind: 'note', path: 'notes/a.md', pinned: false },
              { kind: 'note', path: 'notes/b.md', pinned: false },
            ],
          },
        ],
        [
          {
            id: 'right',
            activeKey: 'note:notes/b.md',
            tabs: [{ kind: 'note', path: 'notes/b.md', pinned: false }],
          },
          { id: 'below', activeKey: null, tabs: [] },
        ],
      ]),
    })
    expect(parsed['/g']).toEqual({
      activeKey: 'split:restored',
      tabs: [
        { kind: 'surface', surface: 'tasks', pinned: false },
        {
          kind: 'split',
          id: 'restored',
          activePane: 'main',
          pinned: false,
          tree: {
            kind: 'split',
            id: 'split-root',
            axis: 'row',
            sizes: [0.5, 0.5],
            children: [
              {
                kind: 'pane',
                id: 'main',
                page: { kind: 'note', path: 'notes/a.md', pinned: false },
              },
              {
                kind: 'split',
                id: 'split-c1',
                axis: 'column',
                sizes: [0.5, 0.5],
                children: [
                  {
                    kind: 'pane',
                    id: 'right',
                    page: { kind: 'note', path: 'notes/b.md', pinned: false },
                  },
                  { kind: 'pane', id: 'below', page: null },
                ],
              },
            ],
          },
        },
      ],
    })
  })

  it('reads a split left with one pane as that page, and a broken document as nothing', () => {
    expect(
      workspaceLayoutSchema.parse({
        '/g': {
          activeKey: 'split:s',
          tabs: [
            {
              kind: 'split',
              id: 's',
              activePane: 'p',
              pinned: true,
              tree: {
                kind: 'pane',
                id: 'p',
                page: { kind: 'note', path: 'notes/a.md', pinned: false },
              },
            },
          ],
        },
      }),
    ).toEqual({
      '/g': {
        activeKey: 'note:notes/a.md',
        tabs: [{ kind: 'note', path: 'notes/a.md', pinned: true }],
      },
    })
    expect(workspaceLayoutSchema.parse('nope')).toEqual({})
  })
})

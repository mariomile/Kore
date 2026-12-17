import { describe, expect, it, vi } from 'vitest'

vi.mock('../indexing/db', () => ({ db: {} }))
vi.mock('../graph/commands', () => ({ shareTargetsWrite: vi.fn() }))

const { shareTargetFolders } = await import('./share-targets')

describe('shareTargetFolders', () => {
  it('offers every folder at any depth, counting the notes under it', () => {
    expect(
      shareTargetFolders([
        'Input/Videos/a.md',
        'Input/Videos/2026/12/b.md',
        'Input/Clippings/c.md',
        'root.md',
      ]),
    ).toEqual([
      { path: 'Input', count: 3 },
      { path: 'Input/Videos', count: 2 },
      { path: 'Input/Clippings', count: 1 },
      { path: 'Input/Videos/2026', count: 1 },
      { path: 'Input/Videos/2026/12', count: 1 },
    ])
  })
})

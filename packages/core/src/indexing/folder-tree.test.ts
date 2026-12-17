import { afterEach, describe, expect, it } from 'vitest'
import { setBridge } from '../ipc/bridge'
import {
  buildFolderTree,
  filterFolderTree,
  findFolder,
  folderTreeAffectedBy,
  hasOwnFolders,
  isProtectedFolder,
  noteFolderCrumbs,
  sameNameFolderHints,
  folderParentCrumbs,
  foldCrumbs,
} from './folder-tree'

describe('buildFolderTree', () => {
  it('nests notes under their folders, folders first, alphabetical with counts', () => {
    const tree = buildFolderTree([
      { path: 'Active/Projects/Kore/Roadmap.md', title: 'Roadmap' },
      { path: 'Active/Projects/Captoo/Pitch.md', title: 'Pitch' },
      { path: 'Active/Projects/Kore/Bugs.md', title: 'bugs' },
      { path: 'Active/Weekly.md', title: 'Weekly' },
      { path: 'Inbox.md', title: 'Inbox' },
    ])

    expect(tree.noteCount).toBe(5)
    expect(tree.notes.map((note) => note.path)).toEqual(['Inbox.md'])
    const [active] = tree.folders
    expect(active).toMatchObject({
      path: 'Active',
      name: 'Active',
      noteCount: 4,
    })
    expect(active?.notes.map((note) => note.title)).toEqual(['Weekly'])
    const projects = active?.folders[0]
    expect(projects?.folders.map((folder) => [folder.path, folder.noteCount])).toEqual([
      ['Active/Projects/Captoo', 1],
      ['Active/Projects/Kore', 2],
    ])
    expect(projects?.folders[1]?.notes.map((note) => note.title)).toEqual(['bugs', 'Roadmap'])
  })
})

describe('hasOwnFolders', () => {
  it("stays false for a vault that keeps only Kore's fixed folders", () => {
    const kore = buildFolderTree([
      { path: 'daily/2026-10-10.md', title: '2026-10-10' },
      { path: 'notes/idea.md', title: 'Idea' },
      { path: 'loose.md', title: 'Loose' },
    ])
    expect(hasOwnFolders(kore)).toBe(false)
    expect(hasOwnFolders(buildFolderTree([{ path: 'CRM/People/Ada.md', title: 'Ada' }]))).toBe(true)
  })

  it('is not moved by the folders Kore files attachments and recordings in', () => {
    const kore = buildFolderTree(
      [{ path: 'notes/idea.md', title: 'Idea' }],
      ['assets', 'audio-memos'],
    )
    expect(hasOwnFolders(kore)).toBe(false)
  })
})

describe('isProtectedFolder', () => {
  it('keeps the folders Kore writes attachments and recordings into in place', () => {
    expect(isProtectedFolder('assets')).toBe(true)
    expect(isProtectedFolder('Assets')).toBe(true)
    expect(isProtectedFolder('audio-memos')).toBe(true)
    // A folder made inside it is the person's own.
    expect(isProtectedFolder('assets/Scans')).toBe(false)
    expect(isProtectedFolder('Projects')).toBe(false)
  })
})

describe('findFolder', () => {
  it('walks to a nested folder by path, and misses unknown ones', () => {
    const tree = buildFolderTree([{ path: 'CRM/People/Ada.md', title: 'Ada' }])

    expect(findFolder(tree, 'CRM/People')?.noteCount).toBe(1)
    expect(findFolder(tree, '')).toBe(tree)
    expect(findFolder(tree, 'CRM/Companies')).toBeNull()
  })
})

describe('folderTreeAffectedBy', () => {
  afterEach(() => {
    setBridge(null)
  })

  const tree = buildFolderTree([
    { path: 'Projects/Kore.md', title: 'Kore' },
    { path: 'inbox.md', title: 'Inbox' },
  ])

  /** Answers the title lookup with `rows`, counting the queries. */
  function indexWithTitles(rows: Array<{ path: string; title: string }>): { queries: number } {
    const seen = { queries: 0 }
    setBridge({
      invoke: async (command) => {
        if (command === 'db_query') {
          seen.queries += 1
          return rows
        }
        return null
      },
      listen: async () => () => {},
    })
    return seen
  }

  it('leaves the tree alone for a body-only save', async () => {
    indexWithTitles([{ path: 'Projects/Kore.md', title: 'Kore' }])
    expect(await folderTreeAffectedBy(tree, [{ path: 'Projects/Kore.md', kind: 'upsert' }])).toBe(
      false,
    )
  })

  it('refreshes for a retitled note', async () => {
    indexWithTitles([{ path: 'inbox.md', title: 'Inbox zero' }])
    expect(await folderTreeAffectedBy(tree, [{ path: 'inbox.md', kind: 'upsert' }])).toBe(true)
  })

  it('refreshes for a new note or a removal without asking the index', async () => {
    const seen = indexWithTitles([])
    expect(await folderTreeAffectedBy(tree, [{ path: 'Projects/New.md', kind: 'upsert' }])).toBe(
      true,
    )
    expect(await folderTreeAffectedBy(tree, [{ path: 'inbox.md', kind: 'remove' }])).toBe(true)
    expect(seen.queries).toBe(0)
  })

  it('refreshes when a held note has lost its index row', async () => {
    indexWithTitles([])
    expect(await folderTreeAffectedBy(tree, [{ path: 'inbox.md', kind: 'upsert' }])).toBe(true)
  })
})

describe('sameNameFolderHints', () => {
  it('names the folder only of notes that share a name with another', () => {
    const hints = sameNameFolderHints([
      { path: 'Captoo/Meetings.md', title: 'Meetings' },
      { path: 'DeepAgent/meetings.md', title: 'meetings' },
      { path: 'Captoo/Roadmap.md', title: 'Roadmap' },
    ])
    expect([...hints]).toEqual([
      ['Captoo/Meetings.md', 'Captoo'],
      ['DeepAgent/meetings.md', 'DeepAgent'],
    ])
  })
})

describe('noteFolderCrumbs', () => {
  it('lists the folders a note lives in, root first', () => {
    expect(noteFolderCrumbs('CRM/People/Ada.md')).toEqual([
      { name: 'CRM', path: 'CRM' },
      { name: 'People', path: 'CRM/People' },
    ])
  })

  it('is empty at the vault root and directly in Kore notes/', () => {
    expect(noteFolderCrumbs('Inbox.md')).toEqual([])
    expect(noteFolderCrumbs('notes/Idea.md')).toEqual([])
  })

  it('keeps notes/ when the note sits in a subfolder of it', () => {
    expect(noteFolderCrumbs('notes/Work/Plan.md')).toEqual([
      { name: 'notes', path: 'notes' },
      { name: 'Work', path: 'notes/Work' },
    ])
  })
})

describe('folderParentCrumbs', () => {
  it('lists the folders above a folder, root first', () => {
    expect(folderParentCrumbs('Active/Goals/Q1')).toEqual([
      { name: 'Active', path: 'Active' },
      { name: 'Goals', path: 'Active/Goals' },
    ])
  })

  it('is empty for a top-level folder', () => {
    expect(folderParentCrumbs('Active')).toEqual([])
  })
})

describe('foldCrumbs', () => {
  const crumbs = folderParentCrumbs('A/B/C/D/E')

  it('keeps a path that fits', () => {
    expect(foldCrumbs(crumbs.slice(0, 2), 2)).toEqual(crumbs.slice(0, 2))
  })

  it('keeps the first and the last max - 1, folding the middle', () => {
    expect(foldCrumbs(crumbs, 3)).toEqual([crumbs[0], null, crumbs[2], crumbs[3]])
    expect(foldCrumbs(crumbs, 2)).toEqual([crumbs[0], null, crumbs[3]])
  })
})

describe('filterFolderTree', () => {
  const tree = buildFolderTree([
    { path: 'CRM/People/Ada.md', title: 'Ada' },
    { path: 'CRM/Companies/Acme.md', title: 'Acme' },
    { path: 'Active/Projects/Kore/Roadmap.md', title: 'Roadmap' },
    { path: 'Inbox/Idea.md', title: 'Idea' },
  ])
  const names = (folder: {
    name: string
    folders: readonly { name: string; folders: readonly unknown[] }[]
  }): string[] => folder.folders.map((child) => child.name)

  it('returns the tree untouched for a blank query', () => {
    expect(filterFolderTree(tree, '  ')).toEqual({ tree, expand: [] })
  })

  it('keeps a matching folder whole under its parents, which open', () => {
    const result = filterFolderTree(tree, 'peo')
    expect(result).not.toBeNull()
    expect(names(result!.tree)).toEqual(['CRM'])
    const crm = result!.tree.folders[0]!
    expect(names(crm)).toEqual(['People'])
    expect(crm.folders[0]!.notes.map((note) => note.title)).toEqual(['Ada'])
    expect(result!.expand).toEqual(['CRM'])
  })

  it('ignores case and accents and returns null when nothing matches', () => {
    expect(names(filterFolderTree(tree, 'KÖRE')!.tree)).toEqual(['Active'])
    expect(filterFolderTree(tree, 'zzz')).toBeNull()
  })
})

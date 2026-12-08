import { describe, expect, it } from 'vitest'
import type { FolderTreeFolder } from '@kore/core'
import {
  ancestorFolders,
  flattenFolders,
  pickFolders,
  suggestFolders,
  visibleFolderRows,
} from './folder-options'

function folder(path: string, folders: FolderTreeFolder[] = []): FolderTreeFolder {
  return { path, name: path.split('/').at(-1) ?? '', folders, notes: [], noteCount: 0 }
}

const tree = folder('', [
  folder('Active', [folder('Active/Projects')]),
  folder('CRM', [folder('CRM/People'), folder('CRM/Companies')]),
])

describe('folder picker options', () => {
  it('lists every folder in tree order, leaving out a moving folder and its subfolders', () => {
    expect(flattenFolders(tree).map((option) => option.path)).toEqual([
      'Active',
      'Active/Projects',
      'CRM',
      'CRM/People',
      'CRM/Companies',
    ])
    expect(flattenFolders(tree, 'CRM').map((option) => option.path)).toEqual([
      'Active',
      'Active/Projects',
    ])
  })

  it('narrows by every typed word and offers a valid new path only', () => {
    const options = flattenFolders(tree)
    const people = pickFolders(options, 'crm peo')
    expect(people.matches.map((option) => option.path)).toEqual(['CRM/People'])
    expect(people.newFolder).toBe('crm peo')
    expect(pickFolders(options, 'crm/people').newFolder).toBeNull()
    expect(pickFolders(options, ' /Archive / 2026/ ').newFolder).toBe('Archive/2026')
    const hidden = pickFolders(options, 'Archive/.git')
    expect(hidden.newFolder).toBeNull()
    expect(hidden.problem).not.toBeNull()
  })

  it('suggests in order without the current folder, the moving subtree or repeats', () => {
    expect(
      suggestFolders(
        ['CRM/People', 'Inbox', 'crm/people', 'Archive', 'Archive/Old', 'Ideas', 'Later'],
        'Inbox',
        'Archive',
      ),
    ).toEqual([
      { path: 'CRM/People', name: 'People', parent: 'CRM' },
      { path: 'Ideas', name: 'Ideas', parent: '' },
      { path: 'Later', name: 'Later', parent: '' },
    ])
  })

  it('ranks search results by how well the name fits, shallow first, set-aside folders last', () => {
    const vault = flattenFolders(
      folder('', [
        folder('Archive', [folder('Archive/Courses')]),
        folder('Learning', [folder('Learning/Courses', [folder('Learning/Courses/2024')])]),
        folder('System', [folder('System/archive', [folder('System/archive/courses-2024')])]),
        folder('Courses'),
      ]),
    )
    expect(pickFolders(vault, 'courses').matches.map((option) => option.path)).toEqual([
      'Courses',
      'Learning/Courses',
      'Learning/Courses/2024',
      'Archive/Courses',
      'System/archive/courses-2024',
    ])
  })

  it('shows the tree top level first, opening only expanded folders, set-aside ones last', () => {
    const vault = folder('', [
      folder('_system', [folder('_system/agent')]),
      folder('Active', [folder('Active/Projects', [folder('Active/Projects/Kore')])]),
      folder('Archive'),
      folder('CRM', [folder('CRM/People')]),
    ])
    expect(visibleFolderRows(vault, new Set())).toEqual([
      { path: 'Active', name: 'Active', parent: '', depth: 0, hasChildren: true, expanded: false },
      { path: 'CRM', name: 'CRM', parent: '', depth: 0, hasChildren: true, expanded: false },
      {
        path: '_system',
        name: '_system',
        parent: '',
        depth: 0,
        hasChildren: true,
        expanded: false,
      },
      {
        path: 'Archive',
        name: 'Archive',
        parent: '',
        depth: 0,
        hasChildren: false,
        expanded: false,
      },
    ])
    const open = visibleFolderRows(vault, new Set(ancestorFolders('Active/Projects/Kore')), 'CRM')
    expect(open.map((row) => [row.path, row.depth, row.expanded])).toEqual([
      ['Active', 0, true],
      ['Active/Projects', 1, true],
      ['Active/Projects/Kore', 2, false],
      ['_system', 0, false],
      ['Archive', 0, false],
    ])
  })
})

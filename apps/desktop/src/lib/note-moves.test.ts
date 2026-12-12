import { describe, expect, it } from 'vitest'
import { movedPath, withMovedPath } from './note-moves'

describe('movedPath', () => {
  it('follows a moved file and everything under a moved folder', () => {
    expect(movedPath('notes/a.md', 'notes/a.md', 'notes/b.md')).toBe('notes/b.md')
    expect(movedPath('Work/plan.base', 'Work', 'Archive/Work')).toBe('Archive/Work/plan.base')
    expect(movedPath('Work/deep/x.pdf', 'Work', 'Old')).toBe('Old/deep/x.pdf')
  })

  it('leaves paths the move does not touch', () => {
    expect(movedPath('Workshop/a.md', 'Work', 'Old')).toBeNull()
    expect(movedPath('notes/a.md', 'notes/b.md', 'notes/c.md')).toBeNull()
  })
})

describe('withMovedPath', () => {
  it('points every route that shows a vault file at its new place', () => {
    expect(
      withMovedPath({ kind: 'base', path: 'Work/plan.base', view: 'Board' }, 'Work', 'Old'),
    ).toEqual({ kind: 'base', path: 'Old/plan.base', view: 'Board' })
    expect(withMovedPath({ kind: 'canvas', path: 'Work/map.canvas' }, 'Work', 'Old')).toEqual({
      kind: 'canvas',
      path: 'Old/map.canvas',
    })
    expect(
      withMovedPath({ kind: 'file', path: 'Work/a.pdf', pinned: true }, 'Work', 'Old'),
    ).toEqual({ kind: 'file', path: 'Old/a.pdf', pinned: true })
  })

  it('leaves surfaces, empty paths and library items alone', () => {
    expect(withMovedPath({ kind: 'canvas', path: null }, 'Work', 'Old')).toBeNull()
    expect(
      withMovedPath({ kind: 'library', root: 'r', path: 'Work/a.pdf' }, 'Work', 'Old'),
    ).toBeNull()
    expect(withMovedPath({ kind: 'tasks' }, 'Work', 'Old')).toBeNull()
  })
})

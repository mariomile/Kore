import { beforeEach, describe, expect, it } from 'vitest'
import {
  moveNoteOpen,
  noteOpens,
  openedDocumentPath,
  recordNoteOpen,
  resetNoteOpensForTests,
} from './note-opens'

describe('note opens', () => {
  beforeEach(() => {
    localStorage.clear()
    resetNoteOpensForTests()
  })

  it('remembers when each document was last opened, per vault', () => {
    recordNoteOpen('/vault', 'a.md', 100)
    recordNoteOpen('/vault', 'b.md', 200)
    recordNoteOpen('/other', 'a.md', 300)
    expect([...noteOpens('/vault')]).toEqual([
      ['a.md', 100],
      ['b.md', 200],
    ])
    expect(noteOpens('/other').get('a.md')).toBe(300)
  })

  it('moves a reopened document to the latest open', () => {
    recordNoteOpen('/vault', 'a.md', 100)
    recordNoteOpen('/vault', 'b.md', 200)
    recordNoteOpen('/vault', 'a.md', 300)
    expect([...noteOpens('/vault').keys()]).toEqual(['b.md', 'a.md'])
    expect(noteOpens('/vault').get('a.md')).toBe(300)
  })

  it('survives a reload from storage', () => {
    recordNoteOpen('/vault', 'a.md', 100)
    resetNoteOpensForTests()
    expect(noteOpens('/vault').get('a.md')).toBe(100)
  })

  it('carries the open time over a rename', () => {
    recordNoteOpen('/vault', 'a.md', 100)
    recordNoteOpen('/vault', 'b.md', 200)
    moveNoteOpen('/vault', 'a.md', 'folder/a.md')
    expect([...noteOpens('/vault')]).toEqual([
      ['folder/a.md', 100],
      ['b.md', 200],
    ])
  })

  it('records notes and files, never other pages', () => {
    expect(openedDocumentPath({ kind: 'note', path: 'a.md' })).toBe('a.md')
    expect(openedDocumentPath({ kind: 'file', path: 'doc.pdf' })).toBe('doc.pdf')
    expect(openedDocumentPath({ kind: 'tasks' })).toBeNull()
  })
})

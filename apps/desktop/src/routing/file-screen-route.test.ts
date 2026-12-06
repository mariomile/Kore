import { describe, expect, it } from 'vitest'
import { fileScreenRoute } from './file-screen-route'

describe('fileScreenRoute', () => {
  it('opens bases, canvases, pages and PDFs as their own screens', () => {
    expect(fileScreenRoute('a/Projects.base', 'Table')).toEqual({
      kind: 'base',
      path: 'a/Projects.base',
      view: 'Table',
    })
    expect(fileScreenRoute('Map.canvas')).toEqual({ kind: 'canvas', path: 'Map.canvas' })
    expect(fileScreenRoute('r/report.HTM')).toEqual({ kind: 'file', path: 'r/report.HTM' })
    expect(fileScreenRoute('assets/deck.pdf')).toEqual({ kind: 'file', path: 'assets/deck.pdf' })
  })

  it('leaves every other file to the viewer or the OS', () => {
    expect(fileScreenRoute('notes.docx')).toBeNull()
    expect(fileScreenRoute('note.md')).toBeNull()
  })
})

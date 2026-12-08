import { describe, expect, it } from 'vitest'
import { isPdfPath, pdfDisplayName } from './pdf-file'

describe('pdf files', () => {
  it('knows a PDF by its extension, whatever the case or fragment', () => {
    expect(isPdfPath('assets/Q3 report.pdf')).toBe(true)
    expect(isPdfPath('Scan.PDF#page=3')).toBe(true)
    expect(isPdfPath('notes/pdf.md')).toBe(false)
  })

  it('names a PDF after its file', () => {
    expect(pdfDisplayName('assets/Framework riferimento.pdf')).toBe('Framework riferimento')
    expect(pdfDisplayName('.pdf')).toBe('.pdf')
  })
})

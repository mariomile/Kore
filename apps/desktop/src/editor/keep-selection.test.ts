import { Schema } from '@prosekit/pm/model'
import { describe, expect, it } from 'vitest'
import { mapAcrossChange } from './keep-selection'

const schema = new Schema({
  nodes: {
    doc: { content: 'paragraph+' },
    paragraph: { content: 'text*' },
    text: {},
  },
})

function doc(...lines: string[]) {
  return schema.node(
    'doc',
    null,
    lines.map((line) => schema.node('paragraph', null, line ? schema.text(line) : [])),
  )
}

describe('mapAcrossChange', () => {
  const before = doc('mine', 'middle', 'end')
  // Positions: "mine" spans 1..5, "middle" 7..13, "end" 15..18.

  it('keeps a caret above the change in place', () => {
    const after = doc('mine', 'middle', 'end and theirs')
    expect(mapAcrossChange(before, after, 3)).toBe(3)
  })

  it('shifts a caret below the change by what was added', () => {
    const after = doc('theirs mine', 'middle', 'end')
    expect(mapAcrossChange(before, after, 10)).toBe(10 + 'theirs '.length)
  })

  it('moves a caret inside a replaced span to its end', () => {
    // "middle" -> "centre" shares the final "e", so the span is 7..12.
    const after = doc('mine', 'centre', 'end')
    expect(mapAcrossChange(before, after, 9)).toBe(12)
  })

  it('handles repeated text around the change without leaving the document', () => {
    const a = doc('aaaa', 'tail')
    const b = doc('aaaaaa', 'tail')
    // The two scans cross inside the run of "a"; the caret after the tail
    // still lands after the tail.
    expect(mapAcrossChange(a, b, 10)).toBe(12)
    expect(mapAcrossChange(a, b, 2)).toBe(2)
  })

  it('leaves identical documents alone', () => {
    expect(mapAcrossChange(before, doc('mine', 'middle', 'end'), 9)).toBe(9)
  })
})

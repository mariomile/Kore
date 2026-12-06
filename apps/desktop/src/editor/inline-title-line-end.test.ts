import { Schema, type Node as ProseMirrorNode } from '@prosekit/pm/model'
import { describe, expect, it } from 'vitest'
import { titleLineEnd } from './inline-title-plugin'

const schema = new Schema({
  nodes: {
    doc: { content: 'block+' },
    paragraph: { group: 'block', content: 'inline*' },
    heading: { group: 'block', content: 'inline*', attrs: { level: { default: 1 } } },
    image: { group: 'inline', inline: true },
    text: { group: 'inline' },
  },
})

function p(text = ''): ProseMirrorNode {
  return schema.node('paragraph', null, text === '' ? [] : [schema.text(text)])
}
function h(level: number, text: string): ProseMirrorNode {
  return schema.node('heading', { level }, [schema.text(text)])
}
const doc = (...blocks: ProseMirrorNode[]): ProseMirrorNode => schema.node('doc', null, blocks)

describe('titleLineEnd', () => {
  it('ends the leading H1', () => {
    expect(titleLineEnd(doc(h(1, 'Plan'), p('Body')))).toBe(5)
  })

  it('looks past blank paragraphs, as the title rule does', () => {
    // Two empty paragraphs (2 positions each), then the H1's content.
    expect(titleLineEnd(doc(p(), p('  '), h(1, 'Plan')))).toBe(2 + 4 + 1 + 4)
  })

  it('has no title when text, an image or another heading comes first', () => {
    expect(titleLineEnd(doc(p('Body'), h(1, 'Later')))).toBeNull()
    expect(
      titleLineEnd(doc(schema.node('paragraph', null, [schema.node('image')]), h(1, 'X'))),
    ).toBeNull()
    expect(titleLineEnd(doc(h(2, 'Section'), h(1, 'Later')))).toBeNull()
  })
})

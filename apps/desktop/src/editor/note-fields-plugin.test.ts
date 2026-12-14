import { Schema, type Node as ProseMirrorNode } from '@prosekit/pm/model'
import { EditorState } from '@prosekit/pm/state'
import type { DecorationSet } from '@prosekit/pm/view'
import { describe, expect, it } from 'vitest'
import { createNoteFieldsPlugin, isTagOnlyParagraph, placeNoteFields } from './note-fields-plugin'

const schema = new Schema({
  nodes: {
    doc: { content: 'block+' },
    paragraph: { group: 'block', content: 'inline*' },
    heading: { group: 'block', content: 'inline*', attrs: { level: { default: 1 } } },
    image: { group: 'inline', inline: true },
    text: { group: 'inline' },
  },
  marks: { mdTag: {} },
})

const tag = (name: string): ProseMirrorNode => schema.text(name, [schema.mark('mdTag')])
const text = (value: string): ProseMirrorNode => schema.text(value)
const p = (...inline: ProseMirrorNode[]): ProseMirrorNode => schema.node('paragraph', null, inline)
const h1 = (title: string): ProseMirrorNode => schema.node('heading', { level: 1 }, [text(title)])
const doc = (...blocks: ProseMirrorNode[]): ProseMirrorNode => schema.node('doc', null, blocks)

const fields = { inlineTitle: false, shown: 'fields' } as const

describe('isTagOnlyParagraph', () => {
  it('accepts a paragraph of only tags and spaces', () => {
    expect(isTagOnlyParagraph(p(tag('#project')))).toBe(true)
    expect(isTagOnlyParagraph(p(tag('#project'), text(' '), tag('#person')))).toBe(true)
  })

  it('rejects a sentence that mentions a tag, and lines without one', () => {
    expect(isTagOnlyParagraph(p(text('See also '), tag('#project'), text(' later')))).toBe(false)
    expect(isTagOnlyParagraph(p(text('   ')))).toBe(false)
    expect(isTagOnlyParagraph(p(tag('#project'), schema.node('image')))).toBe(false)
    expect(isTagOnlyParagraph(h1('#project'))).toBe(false)
  })
})

describe('placeNoteFields', () => {
  it('goes right under the title line, collapsing a membership line there', () => {
    const note = doc(h1('Project'), p(tag('#project')), p(text('Body')))
    const under = note.child(0).nodeSize
    expect(placeNoteFields(note, fields)).toEqual({
      pos: under,
      membership: [{ from: under, to: under + note.child(1).nodeSize }],
    })
  })

  it('goes under a title behind blank lines', () => {
    const note = doc(p(), p(text('  ')), h1('Project'), p(text('Body')))
    const under = note.child(0).nodeSize + note.child(1).nodeSize + note.child(2).nodeSize
    expect(placeNoteFields(note, fields)?.pos).toBe(under)
  })

  it('goes under the drawn name, at the top', () => {
    const note = doc(p(tag('#project')), p(text('Body')))
    expect(placeNoteFields(note, { inlineTitle: true, shown: 'bare' })).toEqual({
      pos: 0,
      membership: [{ from: 0, to: note.child(0).nodeSize }],
    })
  })

  it('goes above the body of a note with no title, unless it only offers a type', () => {
    const note = doc(p(), p(tag('#project')), p(text('Body')), p(tag('#later')))
    const first = note.child(0).nodeSize
    const last = note.content.size - note.lastChild!.nodeSize
    expect(placeNoteFields(note, fields)).toEqual({
      pos: 0,
      membership: [
        { from: first, to: first + note.child(1).nodeSize },
        { from: last, to: note.content.size },
      ],
    })
    expect(placeNoteFields(note, { inlineTitle: false, shown: 'bare' })).toBeNull()
  })

  it('draws nothing when the fields show nothing', () => {
    expect(placeNoteFields(doc(h1('Project')), { inlineTitle: false, shown: 'none' })).toBeNull()
  })
})

describe('createNoteFieldsPlugin', () => {
  it('keeps one decoration set while the body is typed in, a new one when the title moves', () => {
    // The state never reads the element; the view mounts it (node tests have no DOM).
    const plugin = createNoteFieldsPlugin({
      mount: {} as HTMLElement,
      shown: { current: 'fields' },
    })
    const decorations = (state: EditorState): DecorationSet =>
      plugin.props.decorations!.call(plugin, state) as DecorationSet
    const opened = EditorState.create({
      doc: doc(h1('Project'), p(text('Body'))),
      plugins: [plugin],
    })
    const first = decorations(opened)

    const typed = opened.apply(opened.tr.insertText(' more', opened.doc.content.size - 1))
    expect(decorations(typed)).toBe(first)

    const retitled = typed.apply(typed.tr.insertText('New ', 1))
    expect(decorations(retitled)).not.toBe(first)
  })
})

import { Schema, type Node as ProseMirrorNode } from '@prosekit/pm/model'
import { EditorState } from '@prosekit/pm/state'
import type { DecorationSet, EditorView } from '@prosekit/pm/view'
import { describe, expect, it } from 'vitest'
import {
  createInlineTitlePlugin,
  hasTitleLine,
  refreshInlineTitle,
  titleLineText,
} from './inline-title-plugin'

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

describe('hasTitleLine', () => {
  it('is an H1 at the top, or behind blank paragraphs only', () => {
    expect(hasTitleLine(doc(h(1, 'Title'), p('body')))).toBe(true)
    expect(hasTitleLine(doc(p(), p('  '), h(1, 'Title')))).toBe(true)
  })

  it('is missing when the note opens with anything else', () => {
    // The Granola note Mario hit: prose, then a `###` section.
    expect(hasTitleLine(doc(p('Progetto: x'), h(3, 'Riassunto')))).toBe(false)
    expect(hasTitleLine(doc(h(2, 'Section'), h(1, 'Late')))).toBe(false)
    expect(hasTitleLine(doc(p('intro'), h(1, 'Late')))).toBe(false)
    // An image-only paragraph is content, not a blank line.
    expect(
      hasTitleLine(doc(schema.node('paragraph', null, [schema.node('image')]), h(1, 'T'))),
    ).toBe(false)
    expect(hasTitleLine(doc(p()))).toBe(false)
  })
})

describe('createInlineTitlePlugin', () => {
  // The state never reads the element; the view mounts it (node tests have no DOM).
  const mount = {} as HTMLElement
  const name: { current: string | null } = { current: null }
  const plugin = createInlineTitlePlugin({ mount, name })
  const decorations = (state: EditorState): DecorationSet => plugin.getState(state)!.decorations

  it('places the title only while the note has no title line, and keeps it across edits', () => {
    let state = EditorState.create({ doc: doc(p('body')), plugins: [plugin] })
    expect(
      decorations(state)
        .find()
        .map((d) => d.from),
    ).toEqual([0])

    // Typing in the body maps the same widget instead of rebuilding it.
    const typed = state.apply(state.tr.insertText('more ', 1))
    expect(
      decorations(typed)
        .find()
        .map((d) => d.from),
    ).toEqual([0])

    // Writing a `#` line hides it; removing the line brings it back.
    state = typed.apply(typed.tr.insert(0, h(1, 'Written')))
    expect(decorations(state).find()).toEqual([])
    const titleSize = state.doc.child(0).nodeSize
    state = state.apply(state.tr.delete(0, titleSize))
    expect(
      decorations(state)
        .find()
        .map((d) => d.from),
    ).toEqual([0])
  })

  it('draws nothing over a note that already has its title', () => {
    const state = EditorState.create({ doc: doc(h(1, 'Title'), p('body')), plugins: [plugin] })
    expect(decorations(state).find()).toEqual([])
  })

  it('also draws the name above a title line that says something else', () => {
    // A CV named `CV Cohere.md` that opens with `# Mario Miletta`.
    let state = EditorState.create({ doc: doc(h(1, 'Mario Miletta'), p('cv')), plugins: [plugin] })
    expect(titleLineText(state.doc)).toBe('Mario Miletta')
    const view = {
      get state() {
        return state
      },
      dispatch: (tr: Parameters<EditorView['dispatch']>[0]) => {
        state = state.apply(tr)
      },
    } as unknown as EditorView
    name.current = 'CV Cohere'
    refreshInlineTitle(view)
    expect(
      decorations(state)
        .find()
        .map((d) => d.from),
    ).toEqual([0])
    // Retitling stays put until the name changes: no flash per keystroke.
    state = state.apply(state.tr.insertText('X', 2))
    expect(decorations(state).find()).toHaveLength(1)
    name.current = 'MXario Miletta'
    refreshInlineTitle(view)
    expect(decorations(state).find()).toEqual([])
    // A swapped-in document is judged afresh.
    state = state.apply(state.tr.replaceWith(0, state.doc.content.size, [h(1, 'Other'), p()]))
    expect(decorations(state).find()).toHaveLength(1)
  })
})

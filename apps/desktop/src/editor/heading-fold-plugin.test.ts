import { markdownToDoc } from '@meowdown/core'
import { EditorState, TextSelection } from '@prosekit/pm/state'
import { describe, expect, it, vi } from 'vitest'
import {
  createHeadingFoldPlugin,
  foldableSections,
  foldedHeadings,
  headingFoldKey,
  toggleFoldAtCaret,
} from './heading-fold-plugin'

const NOTE = [
  '# Title',
  '',
  '## Work',
  '',
  'Intro',
  '',
  '### Calls',
  '',
  'Call notes',
  '',
  '## Home',
  '',
  'Groceries',
  '',
  '## Empty',
  '',
].join('\n')

function stateWith(initial: string[]): EditorState {
  return EditorState.create({
    doc: markdownToDoc(NOTE),
    plugins: [createHeadingFoldPlugin({ initial: new Set(initial), onChange: vi.fn() })],
  })
}

/** The text of every block the fold hides: the node decorations on non-headings. */
function hiddenTexts(state: EditorState): string[] {
  const decorations = headingFoldKey.getState(state)?.decorations.find() ?? []
  return decorations.flatMap((decoration) => {
    const node = state.doc.nodeAt(decoration.from)
    return node !== null &&
      node.type.name !== 'heading' &&
      decoration.to === decoration.from + node.nodeSize
      ? [node.textContent]
      : []
  })
}

function caretIn(state: EditorState, text: string): EditorState {
  let pos = -1
  state.doc.descendants((node, offset) => {
    if (pos === -1 && node.isText && node.text?.startsWith(text) === true) {
      pos = offset + 1
    }
  })
  return state.apply(state.tr.setSelection(TextSelection.create(state.doc, pos)))
}

describe('heading folds', () => {
  it('finds every foldable section, skipping the title and empty headings', () => {
    expect(foldableSections(markdownToDoc(NOTE)).map((section) => section.key)).toEqual([
      '2:Work',
      '3:Calls',
      '2:Home',
    ])
  })

  it('hides a folded section down to the next heading at its level or above', () => {
    const work = stateWith(['2:Work'])
    expect(hiddenTexts(work)).toEqual(['Intro', 'Call notes'])
    // The nested heading hides too.
    const calls = foldableSections(work.doc).find((section) => section.key === '3:Calls')
    expect(
      headingFoldKey
        .getState(work)
        ?.decorations.find(calls?.pos, calls?.bodyFrom)
        .filter((decoration) => decoration.from === calls?.pos && decoration.to === calls.bodyFrom),
    ).toHaveLength(1)
    expect(hiddenTexts(stateWith(['3:Calls']))).toEqual(['Call notes'])
  })

  it('unfolds a section when the caret moves into it', () => {
    const state = caretIn(stateWith(['2:Home']), 'Groceries')
    expect([...foldedHeadings(state)]).toEqual([])
  })

  it('forgets the fold of a heading that is renamed', () => {
    const state = stateWith(['2:Home'])
    const home = foldableSections(state.doc).find((section) => section.key === '2:Home')
    const renamed = state.apply(state.tr.insertText('!', (home?.bodyFrom ?? 0) - 1))
    expect([...foldedHeadings(renamed)]).toEqual([])
    expect(hiddenTexts(renamed)).toEqual([])
  })

  it('toggles the section around the caret and parks the caret on its heading', () => {
    let state = caretIn(stateWith([]), 'Call notes')
    toggleFoldAtCaret(state, (tr) => {
      state = state.apply(tr)
    })
    expect([...foldedHeadings(state)]).toEqual(['3:Calls'])
    expect(state.selection.$head.parent.textContent).toBe('Calls')
  })
})

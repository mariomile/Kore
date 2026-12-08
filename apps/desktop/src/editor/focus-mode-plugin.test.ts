import { markdownToDoc } from '@meowdown/core'
import { EditorState, TextSelection } from '@prosekit/pm/state'
import { DecorationSet } from '@prosekit/pm/view'
import { describe, expect, it } from 'vitest'
import { countWords } from '@/lib/focus-mode'
import { createFocusModePlugin } from './focus-mode-plugin'

describe('focus mode', () => {
  it('marks only the top-level block holding the caret', () => {
    const plugin = createFocusModePlugin()
    const doc = markdownToDoc(['# Title', '', 'First', '', '- Second', ''].join('\n'))
    let caret = -1
    doc.descendants((node, pos) => {
      if (node.isText && node.text === 'Second') caret = pos + 1
    })
    const state = EditorState.create({
      doc,
      plugins: [plugin],
      selection: TextSelection.create(doc, caret),
    })
    const set = plugin.props.decorations?.call(plugin, state)
    const decorations = set instanceof DecorationSet ? set.find() : []
    expect(decorations).toHaveLength(1)
    const marked = state.doc.nodeAt(decorations[0]?.from ?? -1)
    expect(marked?.textContent).toBe('Second')
    expect(state.doc.resolve(decorations[0]?.from ?? 0).depth).toBe(0)
  })

  it('counts words the way writers do', () => {
    expect(countWords('')).toBe(0)
    expect(countWords('  Ship the\nKore V2  pass ')).toBe(5)
  })
})

import { describe, expect, it } from 'vitest'
import {
  neighbourPane,
  paneLeaves,
  removePaneLeaf,
  splitPaneLeaf,
  swapPaneLeaves,
  type PaneLeaf,
  type PaneTree,
} from './pane-tree'

const leaf = (id: string): PaneLeaf<string> => ({ kind: 'pane', id, page: id })

/** Two notes on top, chat full width below (the approved mock). */
function mockTree(): PaneTree<string> {
  const two = splitPaneLeaf<string>(leaf('a'), 'a', 'right', leaf('b'), 'top')
  return splitPaneLeaf(two, 'top', 'bottom', leaf('chat'), 'root')
}

describe('pane tree', () => {
  it('nests splits freely and finds neighbours by geometry', () => {
    const tree = splitPaneLeaf<string>(
      splitPaneLeaf<string>(leaf('a'), 'a', 'right', leaf('b'), 'row'),
      'a',
      'bottom',
      leaf('chat'),
      'left-column',
    )
    expect(paneLeaves(tree).map((entry) => entry.id)).toEqual(['a', 'chat', 'b'])
    expect(neighbourPane(tree, 'chat', 'right')).toBe('b')
    expect(neighbourPane(tree, 'b', 'left')).toBe('a')
    expect(neighbourPane(tree, 'a', 'down')).toBe('chat')
    expect(neighbourPane(tree, 'a', 'up')).toBeNull()
  })

  it('joins a split along the same axis and halves the target share', () => {
    const tree = splitPaneLeaf<string>(
      splitPaneLeaf<string>(leaf('a'), 'a', 'right', leaf('b'), 'row'),
      'b',
      'right',
      leaf('c'),
      'unused',
    )
    expect(tree).toMatchObject({ kind: 'split', id: 'row', sizes: [0.5, 0.25, 0.25] })
  })

  it('collapses a split down to its last child when panes close', () => {
    const tree = splitPaneLeaf<string>(leaf('a'), 'a', 'right', leaf('b'), 'row')
    expect(removePaneLeaf(tree, 'b')).toEqual(leaf('a'))
    expect(removePaneLeaf(leaf('a'), 'a')).toBeNull()
    expect(removePaneLeaf(tree, 'missing')).toBe(tree)
  })

  it('swaps two panes', () => {
    const tree = splitPaneLeaf<string>(leaf('a'), 'a', 'right', leaf('b'), 'row')
    expect(paneLeaves(swapPaneLeaves(tree, 'a', 'b')).map((entry) => entry.id)).toEqual(['b', 'a'])
  })

  it('keeps the mock layout: chat below spans both notes', () => {
    const tree = mockTree()
    expect(neighbourPane(tree, 'a', 'down')).toBe('chat')
    expect(neighbourPane(tree, 'b', 'down')).toBe('chat')
  })
})

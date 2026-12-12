import { afterEach, describe, expect, it, vi } from 'vitest'
import type { EditorView } from '@prosekit/pm/view'
import {
  branchDragOut,
  DROP_TARGET_ATTRIBUTE,
  liftBranchByTouch,
  trackBranchDragOut,
} from './branch-drag-out'

const view = {} as EditorView
let untrack = (): void => {}

afterEach(() => {
  untrack()
  document.body.replaceChildren()
})

function day(date: string): DOMRect {
  const cell = document.createElement('button')
  cell.setAttribute(DROP_TARGET_ATTRIBUTE, date)
  cell.style.cssText = 'display:block;width:40px;height:40px'
  document.body.append(cell)
  return cell.getBoundingClientRect()
}

describe('liftBranchByTouch', () => {
  it('marks the day under the finger and moves the block there on release', () => {
    const move = vi.fn(async () => true)
    untrack = trackBranchDragOut(view, (pos) => (pos === 3 ? move : null))
    const friday = day('2026-12-11')
    const lifted = liftBranchByTouch(view, 3, (date) => ({
      path: `daily/${date}.md`,
      target: date,
      title: date,
    }))
    expect(lifted).not.toBeNull()
    expect(branchDragOut.get()?.over).toBeNull()
    expect(lifted!.at(friday.left + 10, friday.top + 10)).toBe(true)
    expect(branchDragOut.get()?.over).toBe('2026-12-11')
    expect(lifted!.drop()).toBe(true)
    expect(move).toHaveBeenCalledWith({
      path: 'daily/2026-12-11.md',
      target: '2026-12-11',
      title: '2026-12-11',
    })
    expect(branchDragOut.get()).toBeNull()
  })

  it('lets go of nothing off a day, and offers no block that cannot move', () => {
    const move = vi.fn(async () => true)
    untrack = trackBranchDragOut(view, (pos) => (pos === 3 ? move : null))
    expect(liftBranchByTouch(view, 9, () => ({ path: '', target: '', title: '' }))).toBeNull()
    const lifted = liftBranchByTouch(view, 3, () => ({ path: '', target: '', title: '' }))!
    expect(lifted.at(-50, -50)).toBe(false)
    expect(lifted.drop()).toBe(false)
    expect(move).not.toHaveBeenCalled()
    expect(branchDragOut.get()).toBeNull()
  })
})

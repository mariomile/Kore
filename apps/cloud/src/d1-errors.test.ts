import { describe, expect, it } from 'vitest'
import { describeFailure, isAllowanceSpent, isUndone } from './d1-errors'

describe('a failed D1 call', () => {
  it.each([
    ["D1_ERROR: Your account has exceeded D1's free tier daily row read limit.", true, true],
    ["D1_ERROR: Your account has exceeded D1's free tier daily row write limit.", true, true],
    ['D1_ERROR: D1 DB is overloaded. Too many requests queued.', false, true],
    ['D1_ERROR: UNIQUE constraint failed: notes.path: SQLITE_CONSTRAINT', false, true],
    ['D1_ERROR: Network connection lost.', false, false],
    [
      'D1_ERROR: D1 DB storage operation exceeded timeout which caused object to be reset.',
      false,
      false,
    ],
    ['D1_ERROR: D1 DB exceeded its CPU time limit and was reset.', false, false],
  ])('%s', (message, spent, undone) => {
    expect(isAllowanceSpent(new Error(message))).toBe(spent)
    expect(isUndone(new Error(message))).toBe(undone)
  })

  it('is told to the logs whole, and an error of our own without its message', () => {
    expect(describeFailure(new Error('D1_ERROR: Network connection lost.'))).toBe(
      'D1_ERROR: Network connection lost.',
    )
    const own = describeFailure(new TypeError('salary: "9000'))
    expect(own).toMatch(/^TypeError at /)
    expect(own).not.toContain('9000')
  })
})

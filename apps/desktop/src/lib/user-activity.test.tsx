import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import { whenUserQuiet } from './user-activity'

const QUIET_MS = 2_000

/** A flag that turns true when `promise` resolves, read without awaiting it. */
function watch(promise: Promise<void>): { resolved: boolean } {
  const state = { resolved: false }
  void promise.then(() => {
    state.resolved = true
  })
  return state
}

// One fake clock for the file: the module remembers the last input across
// tests, so every test starts by letting that input age past the quiet time.
beforeAll(() => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'performance'] })
})
afterAll(() => {
  vi.useRealTimers()
})
beforeEach(async () => {
  await vi.advanceTimersByTimeAsync(QUIET_MS)
})

describe('whenUserQuiet', () => {
  it('resolves at once while the user is away', async () => {
    const wait = watch(whenUserQuiet(QUIET_MS))
    await vi.advanceTimersByTimeAsync(0)
    expect(wait.resolved).toBe(true)
  })

  it.each(['keydown', 'input', 'pointerdown', 'touchmove'])(
    'waits out the quiet time after a %s',
    async (type) => {
      document.body.dispatchEvent(new Event(type, { bubbles: true }))
      const wait = watch(whenUserQuiet(QUIET_MS))
      await vi.advanceTimersByTimeAsync(QUIET_MS - 1)
      expect(wait.resolved).toBe(false)
      await vi.advanceTimersByTimeAsync(1)
      expect(wait.resolved).toBe(true)
    },
  )

  it('starts the quiet time again at every input, scrolling included', async () => {
    const scroller = document.createElement('div')
    document.body.append(scroller)
    try {
      document.body.dispatchEvent(new Event('keydown', { bubbles: true }))
      const wait = watch(whenUserQuiet(QUIET_MS))
      await vi.advanceTimersByTimeAsync(QUIET_MS - 500)
      // A scroll does not bubble: only the capture phase carries it up.
      scroller.dispatchEvent(new Event('scroll'))
      await vi.advanceTimersByTimeAsync(QUIET_MS - 1)
      expect(wait.resolved).toBe(false)
      await vi.advanceTimersByTimeAsync(1)
      expect(wait.resolved).toBe(true)
    } finally {
      scroller.remove()
    }
  })
})

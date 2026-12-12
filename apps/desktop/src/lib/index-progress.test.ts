import { afterEach, describe, expect, it, vi } from 'vitest'
import { getIndexProgress, setIndexProgress, subscribeIndexProgress } from './index-progress'

afterEach(() => {
  vi.restoreAllMocks()
  setIndexProgress(null)
})

describe('index progress store', () => {
  it('publishes progress to subscribers and exposes the snapshot', () => {
    const listener = vi.fn()
    const unsubscribe = subscribeIndexProgress(listener)

    setIndexProgress({ done: 16, total: 3000, worked: 16, fromEmpty: true })
    expect(listener).toHaveBeenCalledTimes(1)
    expect(getIndexProgress()).toEqual({ done: 16, total: 3000, worked: 16, fromEmpty: true })

    setIndexProgress(null)
    expect(listener).toHaveBeenCalledTimes(2)
    expect(getIndexProgress()).toBeNull()
    unsubscribe()
  })

  it('drops value-equal updates — per-tick reporters must not re-render the pill', () => {
    const listener = vi.fn()
    const unsubscribe = subscribeIndexProgress(listener)

    setIndexProgress({ done: 16, total: 3000, worked: 0, fromEmpty: true })
    setIndexProgress({ done: 16, total: 3000, worked: 0, fromEmpty: true }) // same values, new object
    expect(listener).toHaveBeenCalledTimes(1)

    setIndexProgress(null)
    setIndexProgress(null) // already clear
    expect(listener).toHaveBeenCalledTimes(2)
    unsubscribe()
  })

  it('paces the ticks of one pass, and publishes its start, end and a new listing at once', () => {
    const now = vi.spyOn(performance, 'now')
    const listener = vi.fn()
    const unsubscribe = subscribeIndexProgress(listener)

    now.mockReturnValue(1_000)
    setIndexProgress({ done: 16, total: 3000, worked: 16, fromEmpty: true })
    now.mockReturnValue(1_100)
    setIndexProgress({ done: 32, total: 3000, worked: 32, fromEmpty: true })
    expect(listener).toHaveBeenCalledTimes(1)
    // The snapshot is the last published tick, not the one held back.
    expect(getIndexProgress()?.done).toBe(16)

    now.mockReturnValue(1_250)
    setIndexProgress({ done: 48, total: 3000, worked: 48, fromEmpty: true })
    expect(listener).toHaveBeenCalledTimes(2)
    expect(getIndexProgress()?.done).toBe(48)

    now.mockReturnValue(1_260)
    setIndexProgress({ done: 48, total: 3100, worked: 48, fromEmpty: true })
    expect(listener).toHaveBeenCalledTimes(3)

    now.mockReturnValue(1_270)
    setIndexProgress(null)
    expect(listener).toHaveBeenCalledTimes(4)
    expect(getIndexProgress()).toBeNull()
    unsubscribe()
  })

  it('stops notifying after unsubscribe', () => {
    const listener = vi.fn()
    subscribeIndexProgress(listener)()

    setIndexProgress({ done: 1, total: 200, worked: 1, fromEmpty: true })
    expect(listener).not.toHaveBeenCalled()
  })
})

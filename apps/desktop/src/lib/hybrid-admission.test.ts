import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { admitHybrid, HYBRID_ADMISSION_DELAY_MS } from './hybrid-admission'

describe('admitHybrid', () => {
  beforeEach(() => {
    vi.useFakeTimers()
  })
  afterEach(() => {
    vi.useRealTimers()
  })

  it('drops a query superseded during its quiet time', async () => {
    const run = vi.fn(async () => 'hits')
    const first = new AbortController()
    const dropped = admitHybrid(first.signal, run)
    const settledDropped = expect(dropped).rejects.toThrow()
    first.abort()
    const kept = admitHybrid(new AbortController().signal, run)
    await vi.advanceTimersByTimeAsync(HYBRID_ADMISSION_DELAY_MS)
    await settledDropped
    await expect(kept).resolves.toBe('hits')
    expect(run).toHaveBeenCalledTimes(1)
  })

  it('runs admitted requests one at a time', async () => {
    let release = (): void => {}
    let running = 0
    let peak = 0
    const slow = async (): Promise<void> => {
      running += 1
      peak = Math.max(peak, running)
      await new Promise<void>((resolve) => {
        release = resolve
      })
      running -= 1
    }
    const first = admitHybrid(new AbortController().signal, slow)
    await vi.advanceTimersByTimeAsync(HYBRID_ADMISSION_DELAY_MS)
    const second = admitHybrid(new AbortController().signal, async () => {
      peak = Math.max(peak, running + 1)
    })
    await vi.advanceTimersByTimeAsync(HYBRID_ADMISSION_DELAY_MS)
    expect(peak).toBe(1)
    release()
    await first
    await second
    expect(peak).toBe(1)
  })
})

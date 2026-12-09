import { afterEach, describe, expect, it, vi } from 'vitest'
import { swallowDismissingTap } from '@/mobile/touch-menu'

describe('swallowDismissingTap', () => {
  afterEach(() => {
    document.body.replaceChildren()
  })

  function setup(): { target: HTMLElement; heard: string[] } {
    const target = document.createElement('div')
    document.body.append(target)
    const heard: string[] = []
    for (const type of ['mousedown', 'mouseup', 'click']) {
      document.body.addEventListener(type, () => {
        heard.push(type)
      })
    }
    return { target, heard }
  }

  it('keeps the rest of the dismissing tap from reaching what lies underneath', () => {
    const { target, heard } = setup()
    const down = new MouseEvent('mousedown', { bubbles: true, cancelable: true })
    target.addEventListener('mousedown', (event) =>
      swallowDismissingTap({ reason: 'outside-press', event }),
    )
    target.dispatchEvent(down)
    target.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true }))
    target.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))
    expect(down.defaultPrevented).toBe(true)
    expect(heard).toEqual([])
    // The next tap goes through.
    target.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))
    expect(heard).toEqual(['click'])
  })

  it('stops swallowing once the tap has had time to end', () => {
    vi.useFakeTimers()
    try {
      const { target, heard } = setup()
      target.addEventListener('mousedown', (event) =>
        swallowDismissingTap({ reason: 'outside-press', event }),
      )
      target.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }))
      vi.advanceTimersByTime(1000)
      target.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true }))
      expect(heard).toEqual(['mouseup'])
    } finally {
      vi.useRealTimers()
    }
  })

  it('leaves other ways of closing alone', () => {
    const { target, heard } = setup()
    target.addEventListener('keydown', (event) =>
      swallowDismissingTap({ reason: 'escape-key', event }),
    )
    target.dispatchEvent(new KeyboardEvent('keydown', { bubbles: true }))
    target.dispatchEvent(new MouseEvent('click', { bubbles: true }))
    expect(heard).toEqual(['click'])
  })
})

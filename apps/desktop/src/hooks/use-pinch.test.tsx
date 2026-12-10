import { cleanup, render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { useState, type ReactElement } from 'react'
import { usePinch, type PinchHandlers } from './use-pinch'

/** A trackpad pinch read as one discrete step per gesture. */

afterEach(async () => {
  await cleanup()
})

function Surface(handlers: PinchHandlers): ReactElement {
  const [element, setElement] = useState<HTMLElement | null>(null)
  usePinch(element, handlers)
  return <div ref={setElement} data-testid="surface" style={{ height: 200 }} />
}

function wheel(target: Element, deltaY: number, ctrlKey = true): WheelEvent {
  const event = new WheelEvent('wheel', { deltaY, ctrlKey, bubbles: true, cancelable: true })
  target.dispatchEvent(event)
  return event
}

describe('usePinch', () => {
  it('fires once per gesture and cancels the page zoom', async () => {
    const onPinchIn = vi.fn()
    render(<Surface onPinchIn={onPinchIn} />)
    await expect.element(page.getByTestId('surface')).toBeInTheDocument()
    const surface = page.getByTestId('surface').element()
    const events = [wheel(surface, 30), wheel(surface, 30), wheel(surface, 30)]
    expect(onPinchIn).toHaveBeenCalledOnce()
    expect(events.every((event) => event.defaultPrevented)).toBe(true)
    // After the gesture settles, the next pinch counts again.
    await vi.waitFor(
      () => {
        wheel(surface, 60)
        expect(onPinchIn).toHaveBeenCalledTimes(2)
      },
      { timeout: 1000, interval: 300 },
    )
  })

  it('leaves plain scrolling alone', async () => {
    const onPinchIn = vi.fn()
    render(<Surface onPinchIn={onPinchIn} />)
    await expect.element(page.getByTestId('surface')).toBeInTheDocument()
    const surface = page.getByTestId('surface').element()
    expect(wheel(surface, 200, false).defaultPrevented).toBe(false)
    expect(onPinchIn).not.toHaveBeenCalled()
  })
})

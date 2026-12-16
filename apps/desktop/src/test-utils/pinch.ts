import { hasGestureEvents } from '@/hooks/use-pinch'

/** Where the fingers are, in client coordinates. */
export interface PinchAt {
  clientX: number
  clientY: number
}

/**
 * One whole trackpad pinch step on `target`, sent the way this engine
 * reports a pinch: a gesture event where it has them (WebKit), a ctrlKey
 * wheel event everywhere else. Returns the event, so a test can check it was
 * cancelled.
 */
export function pinch(
  target: Element,
  direction: 'in' | 'out',
  at: PinchAt = { clientX: 0, clientY: 0 },
): Event {
  const event = hasGestureEvents()
    ? Object.assign(new Event('gesturechange', { bubbles: true, cancelable: true }), {
        ...at,
        scale: direction === 'in' ? 0.5 : 2,
      })
    : new WheelEvent('wheel', {
        ...at,
        deltaY: direction === 'in' ? 60 : -60,
        ctrlKey: true,
        bubbles: true,
        cancelable: true,
      })
  target.dispatchEvent(event)
  return event
}

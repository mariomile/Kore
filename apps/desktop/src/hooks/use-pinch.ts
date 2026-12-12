import { useEffect, useRef } from 'react'

/** Where a pinch happened, in client coordinates. */
export interface PinchPoint {
  x: number
  y: number
}

export interface PinchHandlers {
  /** Fingers closed: zoom out. */
  onPinchIn?: (point: PinchPoint) => void
  /** Fingers opened: zoom in. */
  onPinchOut?: (point: PinchPoint) => void
}

/** Accumulated ctrl-wheel delta that counts as a deliberate pinch. */
const WHEEL_THRESHOLD = 40
/** WebKit gesture scale past which a pinch counts (and its inverse). */
const SCALE_THRESHOLD = 0.8
/** Quiet time that ends one pinch, so the next can fire again. */
const GESTURE_END_MS = 220

/** WebKit's trackpad gesture event (not in the DOM lib). */
interface GestureEvent extends UIEvent {
  scale: number
  clientX: number
  clientY: number
}

/** Whether this engine reports a pinch as `gesture*` events (WebKit on Apple platforms). */
export function hasGestureEvents(): boolean {
  return 'GestureEvent' in window
}

/**
 * A trackpad pinch on `element`, read as one discrete step: each gesture
 * fires `onPinchIn` or `onPinchOut` at most once, and is cancelled so the
 * page never zooms. WebKit (the Tauri webview on Mac and iPhone) reports a
 * pinch as `gesture*` events; an engine without them (Chromium, on Windows)
 * reports it as ctrlKey wheel events. Only the engine's own kind is listened
 * for: a wheel listener that may cancel makes WebKit ask the page before it
 * starts to scroll the element, so each scroll of the daily page began only
 * once the main thread had answered.
 */
export function usePinch(element: HTMLElement | null, handlers: PinchHandlers): void {
  const handlersRef = useRef(handlers)
  useEffect(() => {
    handlersRef.current = handlers
  })

  useEffect(() => {
    if (element === null) return
    let wheelDelta = 0
    let fired = false
    let idle: ReturnType<typeof setTimeout> | undefined

    const settle = (): void => {
      clearTimeout(idle)
      idle = setTimeout(() => {
        wheelDelta = 0
        fired = false
      }, GESTURE_END_MS)
    }
    const fire = (direction: 'in' | 'out', point: PinchPoint): void => {
      if (fired) return
      const handler =
        direction === 'in' ? handlersRef.current.onPinchIn : handlersRef.current.onPinchOut
      if (handler === undefined) return
      fired = true
      handler(point)
    }

    const handleWheel = (event: WheelEvent): void => {
      if (!event.ctrlKey) return
      event.preventDefault()
      settle()
      wheelDelta += event.deltaY
      const point = { x: event.clientX, y: event.clientY }
      if (wheelDelta > WHEEL_THRESHOLD) fire('in', point)
      else if (wheelDelta < -WHEEL_THRESHOLD) fire('out', point)
    }
    const handleGesture = (event: Event): void => {
      event.preventDefault()
      settle()
      const { scale, clientX, clientY } = event as GestureEvent
      const point = { x: clientX, y: clientY }
      if (scale < SCALE_THRESHOLD) fire('in', point)
      else if (scale > 1 / SCALE_THRESHOLD) fire('out', point)
    }

    if (hasGestureEvents()) {
      element.addEventListener('gesturestart', handleGesture)
      element.addEventListener('gesturechange', handleGesture)
    } else {
      element.addEventListener('wheel', handleWheel, { passive: false })
    }
    return () => {
      clearTimeout(idle)
      element.removeEventListener('wheel', handleWheel)
      element.removeEventListener('gesturestart', handleGesture)
      element.removeEventListener('gesturechange', handleGesture)
    }
  }, [element])
}

import { useEffect, useRef, type PointerEvent as ReactPointerEvent } from 'react'
import { haptic } from '@/lib/haptics'

/** How long a still finger must rest before the press takes hold (iOS context menus wait about this long). */
export const LONG_PRESS_MS = 450

/** Finger travel (px) that turns the press into a scroll or a swipe instead. */
const MOVE_TOLERANCE = 10

/** How long the page stays unselectable after a press ends (WebKit's selection gesture lags the finger). */
const SELECTION_RESTORE_MS = 300

let selectionLocks = 0
let savedUserSelect = ''
let restoreTimer: ReturnType<typeof setTimeout> | null = null

/**
 * Keep WebKit's text-selection gesture out of a press, as React Aria's
 * press handling does on iOS. A finger resting on text starts an invisible
 * selection (the callout is off app-wide) that the next tap is spent
 * clearing, so the first tap after a hold did nothing.
 */
function lockTextSelection(): () => void {
  if (restoreTimer !== null) {
    clearTimeout(restoreTimer)
    restoreTimer = null
  } else if (selectionLocks === 0) {
    const root = document.documentElement.style
    savedUserSelect = root.getPropertyValue('-webkit-user-select')
    root.setProperty('-webkit-user-select', 'none')
  }
  selectionLocks += 1
  let released = false
  return () => {
    if (released) {
      return
    }
    released = true
    selectionLocks -= 1
    if (selectionLocks > 0) {
      return
    }
    restoreTimer = setTimeout(() => {
      restoreTimer = null
      if (selectionLocks === 0) {
        document.documentElement.style.setProperty('-webkit-user-select', savedUserSelect)
      }
    }, SELECTION_RESTORE_MS)
  }
}

interface PendingPress {
  pointerId: number
  startX: number
  startY: number
  timer: ReturnType<typeof setTimeout>
}

export interface LongPressHandlers<T extends Element> {
  onPointerDown: (event: ReactPointerEvent<T>) => void
  onPointerMove: (event: ReactPointerEvent<T>) => void
  onPointerUp: (event: ReactPointerEvent<T>) => void
  onPointerCancel: (event: ReactPointerEvent<T>) => void
}

export interface LongPress<T extends Element> {
  handlers: LongPressHandlers<T>
  /** True from the moment the press took hold until the finger lifts. */
  isHeld: () => boolean
  /**
   * Consume the click WebKit may send when the held finger lifts. Call it
   * first in the element's click handler: true exactly once after a press
   * that took hold (ignore that click), false for a plain tap.
   */
  consumeClick: () => boolean
}

/**
 * A touch long-press, the gesture Kore Native uses for every "hold for more"
 * menu: a still finger held for {@link LONG_PRESS_MS} plays a `lift` haptic
 * and calls `onLongPress` with the pressed element. Moving past a few pixels
 * hands the touch back to scrolling or swiping; mouse and pen never fire it.
 * Spread the handlers next to any other gesture's (merge them where both
 * listen to the same event).
 */
export function useLongPress<T extends HTMLElement>(
  onLongPress: (element: T) => void,
  enabled = true,
): LongPress<T> {
  const pendingRef = useRef<PendingPress | null>(null)
  const heldRef = useRef(false)
  const suppressClickRef = useRef(false)
  const onLongPressRef = useRef(onLongPress)
  onLongPressRef.current = onLongPress

  const unlockSelectionRef = useRef<(() => void) | null>(null)

  const cancel = (): void => {
    const pending = pendingRef.current
    if (pending !== null) {
      clearTimeout(pending.timer)
      pendingRef.current = null
    }
  }

  const end = (): void => {
    cancel()
    unlockSelectionRef.current?.()
  }

  useEffect(() => end, [])

  const release = (event: ReactPointerEvent<T>): void => {
    if (pendingRef.current?.pointerId === event.pointerId || heldRef.current) {
      end()
    }
    heldRef.current = false
  }

  return {
    handlers: {
      onPointerDown: (event) => {
        end()
        heldRef.current = false
        suppressClickRef.current = false
        if (!enabled || event.pointerType !== 'touch' || !event.isPrimary) {
          return
        }
        const element = event.currentTarget
        // Unlocked when this finger lifts anywhere: a menu that opened over
        // the element must not leave the whole page unselectable.
        const unlock = lockTextSelection()
        const pointerId = event.pointerId
        const onLift = (lift: PointerEvent): void => {
          if (lift.pointerId === pointerId) {
            unlockSelectionRef.current?.()
          }
        }
        unlockSelectionRef.current = () => {
          unlockSelectionRef.current = null
          window.removeEventListener('pointerup', onLift, true)
          window.removeEventListener('pointercancel', onLift, true)
          unlock()
        }
        window.addEventListener('pointerup', onLift, { capture: true })
        window.addEventListener('pointercancel', onLift, { capture: true })
        pendingRef.current = {
          pointerId: event.pointerId,
          startX: event.clientX,
          startY: event.clientY,
          timer: setTimeout(() => {
            pendingRef.current = null
            heldRef.current = true
            suppressClickRef.current = true
            haptic('lift')
            onLongPressRef.current(element)
          }, LONG_PRESS_MS),
        }
      },
      onPointerMove: (event) => {
        const pending = pendingRef.current
        if (pending === null || pending.pointerId !== event.pointerId) {
          return
        }
        if (
          Math.hypot(event.clientX - pending.startX, event.clientY - pending.startY) >
          MOVE_TOLERANCE
        ) {
          end()
        }
      },
      onPointerUp: release,
      onPointerCancel: release,
    },
    isHeld: () => heldRef.current,
    consumeClick: () => {
      if (!suppressClickRef.current) {
        return false
      }
      suppressClickRef.current = false
      return true
    },
  }
}

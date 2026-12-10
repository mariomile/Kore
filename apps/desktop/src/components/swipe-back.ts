import { useEffect, useRef, useState, type RefObject } from 'react'
import { haptic } from '@/lib/haptics'

/** Past this share of the pane's width, letting go goes back. */
const COMMIT_SHARE = 0.3
/** A gesture ends once the trackpad sends nothing for this long. */
const GESTURE_END_MS = 140
/** The trackpad's momentum tail after a gesture never starts another. */
const COOLDOWN_MS = 450
/** How long the page takes to finish sliding out, or back in. */
const SETTLE_MS = 200

export type SwipeBackPhase = 'idle' | 'dragging' | 'settling'

interface SwipeBackOptions {
  /** Whether there is a page to go back to right now. */
  readonly enabled: boolean
  /** Runs once the page has slid all the way out. */
  readonly onCommit: () => void
}

/**
 * The Mac's two-finger swipe back, on a pane: the page follows the fingers
 * to the right over the page Back lands on, and goes back when let go past
 * a third of the way (else it slides home). Trackpad swipes reach a webview
 * as horizontal wheel events with no phases, so a pause ends the gesture.
 * The offset lives in the surface's `--swipe-x` property, never in React
 * state, so a swipe re-renders nothing per frame; `phase` changes only at
 * its start and end.
 */
export function useSwipeBack(
  surface: RefObject<HTMLElement | null>,
  { enabled, onCommit }: SwipeBackOptions,
): SwipeBackPhase {
  const [phase, setPhase] = useState<SwipeBackPhase>('idle')
  const live = useRef({ enabled, onCommit })
  live.current = { enabled, onCommit }

  useEffect(() => {
    const node = surface.current
    if (node === null) {
      return
    }
    let offset = 0
    let dragging = false
    let quietUntil = 0
    let endTimer: number | undefined
    let settleTimer: number | undefined

    const place = (x: number): void => {
      offset = x
      node.style.setProperty('--swipe-x', `${x}px`)
    }
    const settle = (): void => {
      dragging = false
      quietUntil = performance.now() + COOLDOWN_MS
      const width = node.clientWidth
      const commit = offset > width * COMMIT_SHARE
      setPhase('settling')
      place(commit ? width : 0)
      if (commit) {
        haptic('snap')
      }
      settleTimer = window.setTimeout(() => {
        settleTimer = undefined
        if (commit) {
          live.current.onCommit()
        }
        place(0)
        setPhase('idle')
      }, SETTLE_MS)
    }
    const onWheel = (event: WheelEvent): void => {
      if (!dragging) {
        const backward = event.deltaX < 0 && Math.abs(event.deltaX) > Math.abs(event.deltaY) * 1.5
        if (
          !live.current.enabled ||
          event.ctrlKey ||
          !backward ||
          performance.now() < quietUntil ||
          settleTimer !== undefined ||
          scrollsLeft(event.target, node)
        ) {
          return
        }
        dragging = true
        setPhase('dragging')
      }
      place(Math.min(node.clientWidth, Math.max(0, offset - event.deltaX)))
      window.clearTimeout(endTimer)
      endTimer = window.setTimeout(settle, GESTURE_END_MS)
    }
    node.addEventListener('wheel', onWheel, { passive: true })
    return () => {
      node.removeEventListener('wheel', onWheel)
      window.clearTimeout(endTimer)
      window.clearTimeout(settleTimer)
    }
  }, [surface])

  return phase
}

/** Whether something between `target` and `surface` would scroll left itself. */
function scrollsLeft(target: EventTarget | null, surface: HTMLElement): boolean {
  for (
    let node = target instanceof Element ? target : null;
    node !== null && node !== surface;
    node = node.parentElement
  ) {
    if (node.scrollLeft > 0 && node.scrollWidth > node.clientWidth) {
      return true
    }
  }
  return false
}

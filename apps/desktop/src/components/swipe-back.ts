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
/** The page on screen: the one child of the surface that slides. */
const PAGE_SELECTOR = ':scope > .kore-swipe-page'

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
 *
 * Every frame is a compositor-only move: the offset is written once per
 * animation frame as the sliding page's own `transform`, never as state or
 * as a custom property on the surface (custom properties inherit, so each
 * write restyled every note the pane keeps warm: ~60 ms a wheel event at
 * 4x CPU). The surface's `data-swipe` is set here too, so the page lifts
 * on the first event instead of a React commit later; `phase` mirrors it
 * for what React draws (the page Back lands on).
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
    let frame: number | undefined
    let sliding: HTMLElement | null = null

    const enter = (next: SwipeBackPhase): void => {
      node.setAttribute('data-swipe', next)
      setPhase(next)
    }
    const paint = (): void => {
      frame = undefined
      if (sliding !== null) {
        sliding.style.transform = `translate3d(${offset}px, 0, 0)`
      }
    }
    const place = (x: number): void => {
      offset = x
      frame ??= requestAnimationFrame(paint)
    }
    const release = (): void => {
      if (frame !== undefined) {
        cancelAnimationFrame(frame)
        frame = undefined
      }
      sliding?.style.removeProperty('transform')
      sliding?.style.removeProperty('transition')
      sliding = null
      offset = 0
    }
    const settle = (): void => {
      dragging = false
      quietUntil = performance.now() + COOLDOWN_MS
      const width = node.clientWidth
      const commit = offset > width * COMMIT_SHARE
      enter('settling')
      if (sliding !== null) {
        sliding.style.transition = 'transform var(--duration-base) var(--ease-swift)'
      }
      place(commit ? width : 0)
      if (commit) {
        haptic('snap')
      }
      settleTimer = window.setTimeout(() => {
        settleTimer = undefined
        if (commit) {
          live.current.onCommit()
        }
        release()
        enter('idle')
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
        sliding = node.querySelector<HTMLElement>(PAGE_SELECTOR)
        if (sliding === null) {
          return
        }
        dragging = true
        enter('dragging')
      }
      place(Math.min(node.clientWidth, Math.max(0, offset - event.deltaX)))
      window.clearTimeout(endTimer)
      endTimer = window.setTimeout(settle, GESTURE_END_MS)
    }
    node.setAttribute('data-swipe', 'idle')
    node.addEventListener('wheel', onWheel, { passive: true })
    return () => {
      node.removeEventListener('wheel', onWheel)
      window.clearTimeout(endTimer)
      window.clearTimeout(settleTimer)
      release()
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

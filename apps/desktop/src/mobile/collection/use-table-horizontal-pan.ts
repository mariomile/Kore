import {
  useCallback,
  useEffect,
  useRef,
  type MouseEvent as ReactMouseEvent,
  type PointerEvent as ReactPointerEvent,
  type RefObject,
  type WheelEvent as ReactWheelEvent,
} from 'react'

/** Horizontal travel (px) before a touch claims column panning over vertical scroll. */
const PAN_THRESHOLD_PX = 8
/** Velocity sampling window (ms) for post-release pan inertia. */
const VELOCITY_WINDOW_MS = 30
/** A velocity sample older than this at release means the finger stopped. */
const VELOCITY_STALE_MS = 4 * VELOCITY_WINDOW_MS
/** Minimum release speed (px/ms) to coast after finger lift. */
const MIN_INERTIA_VELOCITY = 0.15

type PanGesture =
  | {
      phase: 'armed'
      pointerId: number
      startX: number
      startY: number
      startScrollX: number
    }
  | {
      phase: 'dragging'
      pointerId: number
      startX: number
      startScrollX: number
      lastX: number
      lastMoveTime: number
      sampleX: number
      sampleTime: number
      velocity: number
    }

interface TableHorizontalPanOptions {
  scrollRef: RefObject<HTMLDivElement | null>
  /** The pinned prefix's width; the rest of the viewport shows the track. */
  frozenWidth: number
  /** Width of everything that pans sideways. */
  panTrackWidth: number
  reducedMotion: boolean
  /** The container's width, reported on mount and on every resize. */
  onViewportWidth: (width: number) => void
}

export interface TableHorizontalPanHandlers {
  onPointerDown: (event: ReactPointerEvent<HTMLDivElement>) => void
  onPointerMove: (event: ReactPointerEvent<HTMLDivElement>) => void
  onPointerUp: (event: ReactPointerEvent<HTMLDivElement>) => void
  onPointerCancel: (event: ReactPointerEvent<HTMLDivElement>) => void
  onWheel: (event: ReactWheelEvent<HTMLDivElement>) => void
  onClickCapture: (event: ReactMouseEvent<HTMLDivElement>) => void
}

/**
 * Sideways column panning for the iPhone table: a touch claims the pan only
 * after it travels further across than down, the offset is strictly clamped
 * and written as `--table-scroll-x` (a GPU transform, so WKWebView never
 * rubber-bands the table off the bezel), and a flick coasts with friction.
 * Vertical scroll stays native. Spread the handlers on the scroll container.
 */
export function useTableHorizontalPan({
  scrollRef,
  frozenWidth,
  panTrackWidth,
  reducedMotion,
  onViewportWidth,
}: TableHorizontalPanOptions): TableHorizontalPanHandlers {
  const scrollXRef = useRef(0)
  const gestureRef = useRef<PanGesture | null>(null)
  const suppressClickRef = useRef(false)
  const inertiaFrameRef = useRef<number | null>(null)

  const stopInertia = useCallback((): void => {
    if (inertiaFrameRef.current !== null) {
      cancelAnimationFrame(inertiaFrameRef.current)
      inertiaFrameRef.current = null
    }
  }, [])

  const maxScrollX = useCallback((): number => {
    const element = scrollRef.current
    if (element === null) {
      return 0
    }
    const availablePanWidth = Math.max(0, element.clientWidth - frozenWidth)
    return availablePanWidth <= 0 ? 0 : Math.max(0, panTrackWidth - availablePanWidth)
  }, [frozenWidth, panTrackWidth, scrollRef])

  const applyScrollX = useCallback(
    (next: number): number => {
      const element = scrollRef.current
      const clamped = Math.max(0, Math.min(maxScrollX(), next))
      scrollXRef.current = clamped
      if (element !== null) {
        element.style.setProperty('--table-scroll-x', `${clamped}px`)
        const scrolled = clamped > 0
        if (element.hasAttribute('data-scrolled-x') !== scrolled) {
          element.toggleAttribute('data-scrolled-x', scrolled)
        }
      }
      return clamped
    },
    [maxScrollX, scrollRef],
  )

  // Track container width so over-wide frozen prefixes step down gracefully,
  // and re-clamp horizontal offset whenever the container or column set resizes.
  useEffect(() => {
    const element = scrollRef.current
    if (element === null) {
      return
    }
    const syncWidth = (): void => {
      onViewportWidth(element.clientWidth)
    }
    syncWidth()
    applyScrollX(scrollXRef.current)
    if (typeof ResizeObserver === 'undefined') {
      return
    }
    const observer = new ResizeObserver(() => {
      syncWidth()
      applyScrollX(scrollXRef.current)
    })
    observer.observe(element)
    return () => {
      observer.disconnect()
      stopInertia()
    }
  }, [applyScrollX, onViewportWidth, scrollRef, stopInertia])

  const startInertia = useCallback(
    (initialVelocity: number): void => {
      stopInertia()
      if (reducedMotion || Math.abs(initialVelocity) < MIN_INERTIA_VELOCITY) {
        return
      }
      let velocity = initialVelocity
      let lastTime = performance.now()
      const step = (now: number): void => {
        const dt = Math.min(32, Math.max(1, now - lastTime))
        lastTime = now
        const previous = scrollXRef.current
        const next = applyScrollX(previous + velocity * dt)
        // Exponential friction tuned for ~16ms frames; hard-stop at either edge.
        velocity *= Math.pow(0.92, dt / 16)
        if (next === previous || Math.abs(velocity) < 0.03) {
          inertiaFrameRef.current = null
          return
        }
        inertiaFrameRef.current = requestAnimationFrame(step)
      }
      inertiaFrameRef.current = requestAnimationFrame(step)
    },
    [applyScrollX, reducedMotion, stopInertia],
  )

  const handlePointerDown = (event: ReactPointerEvent<HTMLDivElement>): void => {
    if (event.pointerType !== 'touch' || !event.isPrimary) {
      return
    }
    stopInertia()
    suppressClickRef.current = false
    gestureRef.current = {
      phase: 'armed',
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      startScrollX: scrollXRef.current,
    }
  }

  const handlePointerMove = (event: ReactPointerEvent<HTMLDivElement>): void => {
    const gesture = gestureRef.current
    if (gesture === null || gesture.pointerId !== event.pointerId) {
      return
    }
    const deltaX = event.clientX - gesture.startX
    if (gesture.phase === 'armed') {
      const absX = Math.abs(deltaX)
      const absY = Math.abs(event.clientY - gesture.startY)
      if (absY >= PAN_THRESHOLD_PX && absY >= absX) {
        gestureRef.current = null
        return
      }
      if (absX < PAN_THRESHOLD_PX || absX <= absY) {
        return
      }
      const limit = maxScrollX()
      // Already at the boundary in the drag direction: do not capture or bounce.
      if (
        limit <= 0 ||
        (deltaX > 0 && gesture.startScrollX <= 0) ||
        (deltaX < 0 && gesture.startScrollX >= limit)
      ) {
        gestureRef.current = null
        return
      }
      try {
        event.currentTarget.setPointerCapture(event.pointerId)
      } catch {
        // Synthetic test events have no live pointer to capture.
      }
      suppressClickRef.current = true
      const nextX = applyScrollX(gesture.startScrollX - deltaX)
      const now = performance.now()
      gestureRef.current = {
        phase: 'dragging',
        pointerId: gesture.pointerId,
        startX: gesture.startX,
        startScrollX: gesture.startScrollX,
        lastX: nextX,
        lastMoveTime: now,
        sampleX: nextX,
        sampleTime: now,
        velocity: 0,
      }
      return
    }

    const nextX = applyScrollX(gesture.startScrollX - deltaX)
    const now = performance.now()
    const elapsed = now - gesture.sampleTime
    gestureRef.current =
      elapsed >= VELOCITY_WINDOW_MS
        ? {
            ...gesture,
            lastX: nextX,
            lastMoveTime: now,
            velocity: (nextX - gesture.sampleX) / elapsed,
            sampleX: nextX,
            sampleTime: now,
          }
        : { ...gesture, lastX: nextX, lastMoveTime: now }
  }

  const releasePan = (event: ReactPointerEvent<HTMLDivElement>, cancelled: boolean): void => {
    const gesture = gestureRef.current
    if (gesture === null || gesture.pointerId !== event.pointerId) {
      return
    }
    gestureRef.current = null
    if (gesture.phase !== 'dragging') {
      return
    }
    try {
      if (event.currentTarget.hasPointerCapture(event.pointerId)) {
        event.currentTarget.releasePointerCapture(event.pointerId)
      }
    } catch {
      // Synthetic test events have no live pointer capture.
    }
    if (!cancelled) {
      const now = performance.now()
      const idleMs = now - gesture.lastMoveTime
      const sampleAge = now - gesture.sampleTime
      let releaseVelocity = 0
      if (idleMs <= VELOCITY_STALE_MS && sampleAge <= VELOCITY_STALE_MS) {
        releaseVelocity =
          gesture.velocity !== 0
            ? gesture.velocity
            : sampleAge > 0
              ? (gesture.lastX - gesture.sampleX) / sampleAge
              : 0
      }
      startInertia(releaseVelocity)
    }
  }

  const handleWheel = (event: ReactWheelEvent<HTMLDivElement>): void => {
    if (Math.abs(event.deltaX) <= Math.abs(event.deltaY) || maxScrollX() <= 0) {
      return
    }
    stopInertia()
    applyScrollX(scrollXRef.current + event.deltaX)
  }

  return {
    onPointerDown: handlePointerDown,
    onPointerMove: handlePointerMove,
    onPointerUp: (event) => releasePan(event, false),
    onPointerCancel: (event) => releasePan(event, true),
    onWheel: handleWheel,
    onClickCapture: (event) => {
      if (suppressClickRef.current) {
        suppressClickRef.current = false
        event.preventDefault()
        event.stopPropagation()
      }
    },
  }
}

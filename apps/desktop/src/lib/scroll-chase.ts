/**
 * How long a remounted page keeps chasing its saved scroll offset. Local note
 * reads resolve in milliseconds; past this the offset is treated as
 * unreachable (the content shrank since it was saved) and the reader's own
 * scrolling takes over.
 */
export const RESTORE_DEADLINE_MS = 2000

/** The reader taking the scroll into their own hands: a press, the wheel, a key. */
const READER_INPUT = ['pointerdown', 'wheel', 'keydown'] as const

/** A scroll container on its way to an offset its content cannot reach yet. */
export interface ScrollChase {
  /**
   * True while the offset is still being chased. The scrolls on the way there
   * are clamped short of it, so they are not where the reader is.
   */
  readonly active: boolean
  /** End the chase, leaving the scroll where it is. Safe to call once ended. */
  readonly stop: () => void
}

const SETTLED: ScrollChase = { active: false, stop: () => {} }

/**
 * Scroll `container` to `offset` when its content may not have arrived yet:
 * the offset is applied now, and again each time one of `growing` (the
 * elements the content arrives in) changes size, until it is reachable. A
 * single scroll would be clamped away while the content is still short. The
 * chase ends when the offset is reached, the reader touches the container,
 * {@link RESTORE_DEADLINE_MS} passes, or it is stopped.
 */
export function chaseScrollOffset(
  container: HTMLElement,
  growing: Iterable<Element>,
  offset: number,
): ScrollChase {
  const reached = (): boolean => {
    container.scrollTop = offset
    return container.scrollTop >= offset - 1
  }
  if (reached()) {
    return SETTLED
  }
  let active = true
  const stop = (): void => {
    if (!active) {
      return
    }
    active = false
    clearTimeout(deadline)
    observer.disconnect()
    for (const input of READER_INPUT) {
      container.removeEventListener(input, stop)
    }
  }
  const observer = new ResizeObserver(() => {
    if (reached()) {
      stop()
    }
  })
  for (const element of growing) {
    observer.observe(element)
  }
  for (const input of READER_INPUT) {
    container.addEventListener(input, stop, { passive: true })
  }
  const deadline = setTimeout(stop, RESTORE_DEADLINE_MS)
  return {
    get active() {
      return active
    },
    stop,
  }
}

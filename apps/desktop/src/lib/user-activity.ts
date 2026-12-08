/**
 * When the user last typed, clicked or scrolled in this window, for background
 * work that must not run on top of their input.
 */

/**
 * `scroll` does not bubble but is captured here for every scroller, momentum
 * included. `input` covers what `keydown` misses on the iPhone (dictation,
 * swipe typing) and `touchmove` a drag that scrolls nothing.
 */
const ACTIVITY_EVENTS = ['keydown', 'input', 'pointerdown', 'touchmove', 'scroll'] as const

let lastActivityAt = -Infinity
let watching = false

function watch(): void {
  if (watching) {
    return
  }
  watching = true
  const mark = (): void => {
    lastActivityAt = performance.now()
  }
  for (const type of ACTIVITY_EVENTS) {
    window.addEventListener(type, mark, { capture: true, passive: true })
  }
}

/**
 * Resolves once the user has left the keyboard and the scroll alone for
 * `quietMs`: at once when they already have. Watching starts with the first
 * call and lasts as long as the window.
 */
export function whenUserQuiet(quietMs: number): Promise<void> {
  watch()
  return new Promise((resolve) => {
    const check = (): void => {
      const remaining = lastActivityAt + quietMs - performance.now()
      if (remaining <= 0) {
        resolve()
      } else {
        setTimeout(check, remaining)
      }
    }
    check()
  })
}

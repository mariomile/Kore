import { useEffect, type RefObject } from 'react'

/**
 * Move focus into a surface once it is on screen, so its shortcuts work the
 * moment you navigate there instead of after a first click.
 *
 * It waits for the first painted frame: focusing during the commit forced the
 * browser to compute style for the whole page React was still writing (10-40
 * ms at 4x CPU on a page change), work it then repeated for the frame.
 */
export function useFocusOnMount(ref: RefObject<HTMLElement | null>): void {
  useEffect(() => {
    const frame = requestAnimationFrame(() => ref.current?.focus({ preventScroll: true }))
    return () => cancelAnimationFrame(frame)
  }, [ref])
}

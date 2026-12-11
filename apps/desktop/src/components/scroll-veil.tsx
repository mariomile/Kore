import { memo, useEffect, useState, type ReactElement } from 'react'
import { cn } from '@/lib/utils'

/** Scrolled past this, the veil is on; within it, the surface is at rest. */
const VEIL_THRESHOLD_PX = 8

interface ScrollVeilProps {
  /**
   * The scroll container whose top edge this veil dissolves. The veil listens
   * to it directly (passive), so surfaces don't thread scroll state through;
   * `null` (the element not yet attached) renders the veil dormant.
   */
  scrollElement: HTMLElement | null
  /**
   * Sizing on top of the stock box (`absolute`, pinned to the wrapper's top
   * edge, `h-12` deep). Surfaces only override to size a deliberate
   * exception.
   */
  className?: string
}

/**
 * The dissolve zone a scroll surface paints at its top edge (Plan 28,
 * Craft's register): scrolled content doesn't hard-clip at the container
 * boundary, it melts into the pane surface through a color fade (the
 * element's background — see `.app-scroll-veil`, which also says why there
 * is no blur). The veil only exists while the container is actually
 * scrolled — at rest it is hidden outright, so resting content stays crisp.
 * Scrolling re-renders nothing but the on/off flip.
 *
 * The offset is never read while rendering: a page that mounts lays out the
 * whole page on that read (50-60 ms at 4x CPU for a daily stream), and the
 * frame lays it out again anyway. A mounted veil reads it a frame later,
 * then on each scroll event, when the layout is already done.
 */
export const ScrollVeil = memo(function ScrollVeil({
  scrollElement,
  className,
}: ScrollVeilProps): ReactElement {
  const [veiled, setVeiled] = useState(false)
  useEffect(() => {
    if (scrollElement === null) {
      return
    }
    const update = () => setVeiled(scrollElement.scrollTop > VEIL_THRESHOLD_PX)
    const frame = requestAnimationFrame(update)
    scrollElement.addEventListener('scroll', update, { passive: true })
    return () => {
      cancelAnimationFrame(frame)
      scrollElement.removeEventListener('scroll', update)
    }
  }, [scrollElement])

  return (
    <div
      aria-hidden
      data-veiled={veiled && scrollElement !== null ? 'true' : undefined}
      className={cn('app-scroll-veil h-12', className)}
    />
  )
})

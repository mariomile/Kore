import { useCallback, useEffect, useRef, type ReactElement, type ReactNode } from 'react'
import { chaseScrollOffset, type ScrollChase } from '@/lib/scroll-chase'
import { cn } from '@/lib/utils'
import { useRouter } from './router'

interface ScrollRestoredProps {
  className?: string
  children: ReactNode
  /**
   * Hands the scroll element itself to the caller (a stable setter) — the
   * ScrollVeil hookup, which needs the element to listen to, not a ref that
   * may still be null when its effect runs.
   */
  elementRef?: (element: HTMLDivElement | null) => void
  /**
   * A history entry with no saved offset leaves the scroll where it is,
   * instead of resetting it to the top. For a container that only ever shows
   * one thing (a warm note tab): coming back to it is a new entry, but the
   * same note, where the reader left it.
   */
  keepUnsavedEntries?: boolean
  /** Every scroll offset, after it is saved to the history entry. */
  onScroll?: (top: number) => void
}

/**
 * A scroll container wired to the router's per-entry scroll memory (Plan 06b):
 * it reports its offset as the user scrolls and restores the saved offset when
 * a history entry is revisited via back/forward. The daily stream does the same
 * through its virtualizer; this is for plain views (note, search).
 *
 * A page built again from nothing (a note that left the pane's warm set) is
 * shorter than its saved offset until its content has loaded, so the offset
 * is chased as the children grow.
 *
 * The container is positioned (`relative`) so absolutely-positioned
 * descendants — `sr-only` controls especially — resolve against it and scroll
 * with the content. Without it they escape to the workspace column at their
 * static offsets, overflowing the frame into a second scrollbar.
 */
export function ScrollRestored({
  className,
  children,
  elementRef,
  keepUnsavedEntries = false,
  onScroll,
}: ScrollRestoredProps): ReactElement {
  const { entryId, saveScrollState, savedScroll, clearScrollState } = useRouter()
  const ref = useRef<HTMLDivElement | null>(null)
  // The offset as the last scroll event left it (a new container sits at 0).
  // Writing `scrollTop` forces a layout of the whole page mid-commit (100 ms
  // for a daily page at 4x CPU), so it is written only when it would move.
  const topRef = useRef(0)

  // The latest restore. While it is still chasing its offset, the clamped
  // scrolls on the way there must not replace the offset the entry saved.
  const restore = useRef<ScrollChase | null>(null)

  // Re-run whenever the history entry changes (back/forward, or note→note in
  // the same mounted container): restore the entry's offset, or reset to the
  // top for an entry that has none — never carry the previous view's position.
  useEffect(() => {
    const saved = savedScroll()
    const container = ref.current
    if (container === null) {
      return
    }
    if (saved === null && keepUnsavedEntries) {
      // The note stays where it stands. When that is its top (built again
      // from nothing), an offset another visit left for its tab is stale:
      // drop it, or the tab would bring the note back down to it.
      if (topRef.current === 0) {
        clearScrollState()
      }
      return
    }
    const target = saved ?? 0
    if (target === topRef.current) {
      return
    }
    const chase = chaseScrollOffset(container, container.children, target)
    restore.current = chase
    // Where the first attempt landed, free to read right after its write.
    topRef.current = container.scrollTop
    return chase.stop
  }, [entryId, savedScroll, clearScrollState, keepUnsavedEntries])

  // Memoized so the callback keeps its identity across renders — an inline
  // arrow would make React detach/re-attach it (null, then the element) on
  // every commit, driving the caller's setter needlessly.
  const mergedRef = useCallback(
    (element: HTMLDivElement | null) => {
      ref.current = element
      elementRef?.(element)
    },
    [elementRef],
  )

  return (
    <div
      ref={mergedRef}
      className={cn(className, 'relative')}
      onScroll={(event) => {
        topRef.current = event.currentTarget.scrollTop
        if (restore.current?.active !== true) {
          saveScrollState(topRef.current)
        }
        onScroll?.(topRef.current)
      }}
    >
      {children}
    </div>
  )
}

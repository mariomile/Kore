import { useCallback, useLayoutEffect, useRef, type RefObject, type UIEvent } from 'react'
import { chaseScrollOffset, type ScrollChase } from '@/lib/scroll-chase'

export interface ScrollRestoreOptions {
  /** The saved offset's key in `memory` (e.g. the slide's ISO day). */
  key: string
  /**
   * Shared offset store, owned by the caller so it outlives this container
   * (carousel slides beyond the mount radius unmount; V1 preserves each day's
   * scroll position across swipes).
   */
  memory: Map<string, number>
  /** The scroll container whose offset is recorded and restored. */
  containerRef: RefObject<HTMLElement | null>
  /** The container's content, observed so the restore re-applies as it grows. */
  contentRef: RefObject<HTMLElement | null>
}

export interface ScrollRestore {
  /**
   * Attach as the container's `onScroll`: records the offset into `memory` —
   * except while a restore is converging, whose clamped intermediate scrolls
   * must not overwrite the saved offset.
   */
  handleScroll: (event: UIEvent<HTMLElement>) => void
  /** Cancel any in-flight restore, forget the saved offset, and jump to the top. */
  resetToTop: () => void
  /**
   * End an in-flight restore without touching the scroll position or the
   * saved offset. An end-of-note focus arrival (the Daily-tab double-tap)
   * must call this before pinning the container to its end — the chase would
   * otherwise re-apply the stale offset on the next content growth and yank
   * the caret back out of view.
   */
  cancelRestore: () => void
}

/**
 * Remount scroll restoration for an asynchronously-filling container: on mount
 * the saved offset is chased as the content grows (see
 * {@link chaseScrollOffset}), until it is reached, the user touches the
 * container, {@link ScrollRestore.resetToTop} or
 * {@link ScrollRestore.cancelRestore} intervenes, or the deadline passes.
 */
export function useScrollRestore({
  key,
  memory,
  containerRef,
  contentRef,
}: ScrollRestoreOptions): ScrollRestore {
  // The latest remount restore. While it is still converging on the saved
  // offset, the scroll events it causes must not overwrite the memory with
  // clamped values, and a jump-to-top reset must stop it first: it would
  // re-apply the old offset as content grows.
  const restoreRef = useRef<ScrollChase | null>(null)

  useLayoutEffect(() => {
    const container = containerRef.current
    const content = contentRef.current
    if (container === null || content === null) {
      return
    }
    const saved = memory.get(key) ?? 0
    if (saved <= 0) {
      return
    }
    const chase = chaseScrollOffset(container, [content], saved)
    restoreRef.current = chase
    return chase.stop
  }, [key, memory, containerRef, contentRef])

  const handleScroll = useCallback(
    (event: UIEvent<HTMLElement>) => {
      if (restoreRef.current?.active !== true) {
        memory.set(key, event.currentTarget.scrollTop)
      }
    },
    [key, memory],
  )

  const resetToTop = useCallback(() => {
    restoreRef.current?.stop()
    memory.delete(key)
    if (containerRef.current) {
      containerRef.current.scrollTop = 0
    }
  }, [key, memory, containerRef])

  const cancelRestore = useCallback(() => {
    restoreRef.current?.stop()
  }, [])

  return { handleScroll, resetToTop, cancelRestore }
}

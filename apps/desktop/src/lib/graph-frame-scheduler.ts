/**
 * One frame at a time, only while the graph is moving or needs a repaint.
 * The renderer returns true to continue the simulation. A settled graph has
 * no pending callback; interaction requests wake it without a polling loop.
 *
 * With a `surface`, frames also stop while it is off screen: a Graph page
 * left warm behind another page (or a tab in the background) would
 * otherwise keep settling a few thousand notes on the thread that paints
 * the page in front, a 100 ms block per frame at 4x CPU. It resumes, where
 * it stopped, once the surface shows again.
 */
export function createGraphFrameScheduler(
  renderFrame: () => boolean,
  surface?: Element,
): {
  request: () => void
  dispose: () => void
} {
  let frameId: number | null = null
  let disposed = false
  // Until the first observation reports, assume showing: the canvas mounts
  // on screen, and its first frame must not wait for the observer.
  let onScreen = true
  /** A frame asked for while off screen, run once the surface shows. */
  let wanted = false

  function paused(): boolean {
    return document.visibilityState === 'hidden' || !onScreen
  }

  function request(): void {
    if (disposed || frameId !== null) {
      return
    }
    if (paused()) {
      wanted = true
      return
    }
    frameId = requestAnimationFrame(frame)
  }

  function frame(): void {
    frameId = null
    if (disposed) {
      return
    }
    if (paused()) {
      wanted = true
      return
    }
    if (renderFrame()) {
      request()
    }
  }

  function cancelPending(): void {
    if (frameId !== null) {
      cancelAnimationFrame(frameId)
      frameId = null
    }
  }

  function resume(): void {
    if (paused()) {
      cancelPending()
      wanted = true
    } else if (wanted) {
      wanted = false
      request()
    }
  }

  function onVisibilityChange(): void {
    if (document.visibilityState !== 'hidden') {
      wanted = true
    }
    resume()
  }

  document.addEventListener('visibilitychange', onVisibilityChange)
  let visibility: IntersectionObserver | null = null
  if (surface !== undefined && typeof IntersectionObserver !== 'undefined') {
    visibility = new IntersectionObserver((entries) => {
      const entry = entries.at(-1)
      if (entry !== undefined) {
        onScreen = entry.isIntersecting
        resume()
      }
    })
    visibility.observe(surface)
  }

  return {
    request,
    dispose: () => {
      disposed = true
      cancelPending()
      document.removeEventListener('visibilitychange', onVisibilityChange)
      visibility?.disconnect()
    },
  }
}

import { flushSync } from 'react-dom'
import { isMobileSurface } from '@/lib/platform-surface'
import { ZOOM_TRANSITION_CLASS } from '@/editor/block-zoom-transition'
import { routesEqual, type Route } from './route'

const PAGE_TRANSITION_CLASS = 'kore-page-transition'
/**
 * The longest the page leaving may stay on screen while the one arriving
 * loads. A local note is ready well inside it; past it the new page shows as
 * it is, so a slow read never holds the window still.
 */
const READY_WAIT_MS = 200
const READY_POLL_MS = 16

/**
 * Whether moving from one route to another crossfades the window. Staying on
 * a route re-anchors it in place, daily routes stay one surface (the stream
 * scrolls to the day), and Settings is a modal with its own entrance.
 */
export function pageTransitionAnimates(from: Route, to: Route): boolean {
  if (routesEqual(from, to)) return false
  const periodic = (route: Route): boolean => route.kind === 'today' || route.kind === 'daily'
  if (periodic(from) && periodic(to)) return false
  if (from.kind === 'settings' || to.kind === 'settings') return false
  if (from.kind === 'graphs' || to.kind === 'graphs') return false
  return true
}

function canAnimate(): boolean {
  return (
    import.meta.env.MODE !== 'test' &&
    !isMobileSurface() &&
    typeof document !== 'undefined' &&
    typeof document.startViewTransition === 'function' &&
    document.visibilityState === 'visible' &&
    !document.documentElement.classList.contains(ZOOM_TRANSITION_CLASS) &&
    !window.matchMedia('(prefers-reduced-motion: reduce)').matches
  )
}

/** A loading placeholder (note or lazy page) still showing in the viewport. */
function loadingOnScreen(): boolean {
  for (const element of document.querySelectorAll<HTMLElement>('.kore-note-loading')) {
    if (!element.checkVisibility()) continue
    const rect = element.getBoundingClientRect()
    if (rect.bottom > 0 && rect.top < window.innerHeight && rect.width > 0) return true
  }
  return false
}

/** Resolves once nothing on screen is still loading, or after the cap. */
function arrivalReady(): Promise<void> {
  const deadline = performance.now() + READY_WAIT_MS
  return new Promise((resolve) => {
    const check = (): void => {
      if (!loadingOnScreen() || performance.now() >= deadline) {
        resolve()
        return
      }
      window.setTimeout(check, READY_POLL_MS)
    }
    check()
  })
}

let latestRun = 0

/**
 * Show a navigation: `commit` tells the views the route moved. Where it can,
 * the page leaving stays on screen until the one arriving has drawn (no blank
 * frame while a note reads or a page's code loads), then the two crossfade
 * (`.kore-page-transition` in index.css). Clicks pass through to the live
 * page meanwhile. Everywhere else (the phone's stack slides its own screens)
 * `commit` runs at once.
 */
export function presentRoute(from: Route, to: Route, commit: () => void): void {
  if (!pageTransitionAnimates(from, to) || !canAnimate()) {
    commit()
    return
  }
  const run = ++latestRun
  const root = document.documentElement
  root.classList.add(PAGE_TRANSITION_CLASS)
  const transition = document.startViewTransition(async () => {
    flushSync(commit)
    await arrivalReady()
  })
  const cleanup = (): void => {
    if (latestRun === run) root.classList.remove(PAGE_TRANSITION_CLASS)
  }
  void transition.finished.then(cleanup, cleanup)
}

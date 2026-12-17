import { routesEqual, type Route } from './route'

/**
 * Whether moving from one route to another plays the page's entrance.
 * Staying on a route re-anchors it in place, daily routes stay one surface
 * (the stream scrolls to the day), and Settings is a modal with its own
 * entrance.
 */
export function pageChangeAnimates(from: Route, to: Route): boolean {
  if (routesEqual(from, to)) return false
  const periodic = (route: Route): boolean => route.kind === 'today' || route.kind === 'daily'
  if (periodic(from) && periodic(to)) return false
  const modal = (route: Route): boolean => route.kind === 'settings' || route.kind === 'graphs'
  return !modal(from) && !modal(to)
}

/**
 * Play the entrance of the page `surface` shows (`[data-page-enter]` in
 * index.css). The page is already drawn, on the frame of the click: it
 * settles in from a softer start, and nothing waits on the motion. The
 * attribute takes turns between two animations with the same keyframes,
 * since only a new animation name starts an entrance over again.
 */
export function playPageEntrance(surface: HTMLElement): void {
  surface.dataset['pageEnter'] = surface.dataset['pageEnter'] === 'a' ? 'b' : 'a'
}

import { isTauri } from '@tauri-apps/api/core'

/**
 * Whether the window draws content under a transparent macOS title bar
 * (`titleBarStyle: "Overlay"` in tauri.conf.json), with the traffic lights
 * floating over the top-left of the webview.
 *
 * True only in the macOS desktop webview: plain-browser dev and other
 * desktop platforms keep their native title bars, and iPadOS — whose user
 * agent masquerades as macOS — is excluded by the touch-point check.
 *
 * This is a *platform* fact, not the current window state. Fullscreen still
 * reports true here (the overlay style is unchanged) even though macOS has
 * hidden the lights — layout that must clear them should go through
 * {@link needsMacosTrafficLightInset} instead. The title-bar *zone* (the
 * top 28px, `h-7`/`pt-7`) still keys off this; it is claimed by
 * `WindowDragRegion`.
 */
export const hasMacosTitleBarOverlay: boolean =
  isTauri() &&
  typeof navigator !== 'undefined' &&
  navigator.userAgent.includes('Macintosh') &&
  navigator.maxTouchPoints === 0

/**
 * Whether chrome should clear the overlaid traffic lights at the window's
 * top-left (see {@link TRAFFIC_LIGHT_CLEARANCE}).
 *
 * The lights occupy the top-left only while the window is in the ordinary
 * windowed/zoomed state. Native fullscreen hides them (they reappear as a
 * hover overlay, not a layout reservation), so the chrome keeps its own
 * left edge there.
 */
export function needsMacosTrafficLightInset(overlay: boolean, isFullscreen: boolean): boolean {
  return overlay && !isFullscreen
}

/**
 * Left padding that clears the traffic lights on the window's 44px title-bar
 * line. The lights sit on that line rather than a band of their own:
 * `trafficLightPosition` in the main window's tauri config ({ x: 15, y: 22 })
 * centres them on it, and the three 14pt lights on a 23pt pitch end at 75pt.
 * Content starts one light-gap (9pt) later, at 84pt from the window edge.
 *
 * - `sidebarRow`: the open sidebar's search row starts at the window edge.
 * - `collapsedStrip`: with the sidebar collapsed, the tab strip starts after
 *   the 44px collapsed rail, so it pads the remaining 40px.
 *
 * Change these together with `trafficLightPosition`.
 */
export const TRAFFIC_LIGHT_CLEARANCE = {
  sidebarRow: 'pl-21',
  collapsedStrip: 'pl-10',
} as const

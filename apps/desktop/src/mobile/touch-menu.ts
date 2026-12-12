/**
 * The finger-sized dress of the shared menu primitives on iPhone: a wider,
 * rounder popup with 44pt rows. Every touch menu (the chat menu, the hold
 * menus on tabs, notes and tasks) wears these so they read as one family.
 */
export const TOUCH_MENU_CONTENT = 'w-72 rounded-2xl p-1.5'
export const TOUCH_MENU_ITEM = 'gap-3 rounded-xl px-3 py-2.5 text-base'
export const TOUCH_MENU_LABEL = 'px-3 pt-2 pb-1 text-sm'
export const TOUCH_MENU_ICON = 'size-5'

/** The compatibility mouse events WebKit sends after a finger lifts. */
const TAP_TAIL = ['mouseup', 'click'] as const
/** Long enough for a tap's whole tail; short enough never to eat a second tap. */
const TAP_TAIL_MS = 400

/**
 * Keep the tap that closed a touch menu from landing underneath. WebKit
 * sends a tap's mouse events after the finger lifts and the menu closes on
 * that `mousedown`; with the menu gone, the same tap's `mouseup` and `click`
 * reach whatever lay below, so a tap above the Daily note to close a menu
 * put the caret in the note and raised the keyboard. Call it from the
 * menu's `onOpenChange` with base-ui's change details.
 */
export function swallowDismissingTap(details: { reason: string; event: Event }): void {
  const { reason, event } = details
  if (reason !== 'outside-press' || event.type !== 'mousedown') {
    return
  }
  // No focus move (the editor's caret) and nothing above the target hears it.
  event.preventDefault()
  event.stopPropagation()
  const swallow = (tail: Event): void => {
    tail.preventDefault()
    tail.stopPropagation()
    if (tail.type === 'click') {
      stop()
    }
  }
  const timer = setTimeout(() => stop(), TAP_TAIL_MS)
  const stop = (): void => {
    clearTimeout(timer)
    for (const type of TAP_TAIL) {
      window.removeEventListener(type, swallow, true)
    }
  }
  for (const type of TAP_TAIL) {
    window.addEventListener(type, swallow, { capture: true })
  }
}

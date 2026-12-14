/**
 * True while the window is shown and focused: the person is looking at it.
 * Background polls of Kore Cloud skip their tick otherwise, since every
 * request reads the Worker's D1, whose free plan caps rows read per day.
 */
export function windowInUse(): boolean {
  return document.visibilityState === 'visible' && document.hasFocus()
}

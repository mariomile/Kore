// What every screen owes a person, whatever it shows. Runs in the page.
//
// Each past layout bug broke one of these: a control under another surface
// (its clicks went to the window's drag strip), words cut with no ellipsis, a
// page wider than its window, a button nobody named, a touch target too small
// for a finger.

/**
 * The problems on screen now, as `{ rule, where }`; `where` names the element
 * by what a person would call it, so it stays the same between runs.
 *
 * Serialized into the page by Playwright: it can use nothing from this module.
 */
export function findLayoutProblems({ touch }) {
  const problems = []
  const viewport = { width: window.innerWidth, height: window.innerHeight }
  const TARGET = 44

  const label = (element) =>
    (
      element.getAttribute('aria-label') ||
      element.innerText ||
      element.getAttribute('placeholder') ||
      element.getAttribute('data-slot') ||
      element.getAttribute('data-testid') ||
      element.tagName.toLowerCase()
    )
      .replaceAll(/\s+/g, ' ')
      .replaceAll(/\d+/g, '#')
      .trim()
      .slice(0, 48)
  const report = (rule, element) => {
    problems.push({ rule, where: label(element) })
  }

  const shown = (element) =>
    element.checkVisibility({ opacityProperty: true, visibilityProperty: true }) &&
    element.closest('[inert], [aria-hidden="true"]') === null

  /** The part of `element` that no scroller or clipping ancestor hides. */
  const visibleBox = (element) => {
    const rect = element.getBoundingClientRect()
    const box = { left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom }
    for (let parent = element.parentElement; parent; parent = parent.parentElement) {
      const style = getComputedStyle(parent)
      if (style.overflowX === 'visible' && style.overflowY === 'visible') continue
      const clip = parent.getBoundingClientRect()
      box.left = Math.max(box.left, clip.left)
      box.right = Math.min(box.right, clip.right)
      box.top = Math.max(box.top, clip.top)
      box.bottom = Math.min(box.bottom, clip.bottom)
    }
    box.left = Math.max(box.left, 0)
    box.top = Math.max(box.top, 0)
    box.right = Math.min(box.right, viewport.width)
    box.bottom = Math.min(box.bottom, viewport.height)
    return { ...box, whole: rect, width: box.right - box.left, height: box.bottom - box.top }
  }

  if (document.documentElement.scrollWidth > viewport.width + 1) {
    report('page wider than its window', document.body)
  }

  const controls = document.querySelectorAll(
    'button, a[href], input, select, textarea, [role="button"], [role="tab"], [role="switch"], [role="menuitem"]',
  )
  for (const control of controls) {
    if (!shown(control) || control.matches(':disabled, [aria-disabled="true"]')) continue
    const box = visibleBox(control)
    if (box.width < 2 || box.height < 2) continue
    // A control half scrolled away is judged when it is whole.
    if (box.width < box.whole.width - 1 || box.height < box.whole.height - 1) continue

    const owner = control.closest('label') ?? control
    const takes = (left, top) => {
      const hit = document.elementFromPoint(left, top)
      return hit !== null && (owner.contains(hit) || hit.closest('label')?.control === control)
    }
    const middle = { left: (box.left + box.right) / 2, top: (box.top + box.bottom) / 2 }
    if (!takes(middle.left, middle.top)) {
      // Under a floating bar at the end of a scroller, a scroll frees it.
      control.scrollIntoView({ block: 'center', behavior: 'instant' })
      const moved = control.getBoundingClientRect()
      if (!takes((moved.left + moved.right) / 2, (moved.top + moved.bottom) / 2)) {
        report('control covered by something else', control)
      }
      continue
    }

    const named =
      control.getAttribute('aria-label') ||
      control.getAttribute('aria-labelledby') ||
      control.getAttribute('title') ||
      control.innerText?.trim() ||
      control.labels?.length ||
      control.getAttribute('placeholder') ||
      control.querySelector('[aria-label], img[alt]:not([alt=""]), title')
    if (!named) report('control without a name', control)

    if (touch && control.closest('p, li, .ProseMirror') === null) {
      const reach = (step) => {
        let far = 0
        while (
          far < TARGET / 2 &&
          takes(middle.left + step.x * (far + 1), middle.top + step.y * (far + 1))
        )
          far += 1
        return far
      }
      const tall = reach({ x: 0, y: 1 }) + reach({ x: 0, y: -1 })
      const wide = reach({ x: 1, y: 0 }) + reach({ x: -1, y: 0 })
      if (Math.min(tall, wide) < TARGET - 2) report('touch target under 44 points', control)
    }
  }

  const words = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
  const seen = new Set()
  for (let node = words.nextNode(); node; node = words.nextNode()) {
    const element = node.parentElement
    if (!node.data.trim() || !element || seen.has(element) || !shown(element)) continue
    seen.add(element)
    const range = document.createRange()
    range.selectNodeContents(node)
    const text = range.getBoundingClientRect()
    if (text.width === 0 || text.height === 0) continue
    for (let parent = element; parent && parent !== document.body; parent = parent.parentElement) {
      const style = getComputedStyle(parent)
      if (style.position === 'fixed') break
      if (style.overflowX === 'visible') continue
      if (style.overflowX === 'auto' || style.overflowX === 'scroll') break
      // An ellipsis or a line clamp is a choice someone made.
      if (style.textOverflow === 'ellipsis' || style.webkitLineClamp !== 'none') break
      const clip = parent.getBoundingClientRect()
      if (clip.width < 2 || clip.height < 2) break
      // Wholly outside is a page of a carousel that waits its turn.
      if (text.left >= clip.right - 1 || text.right <= clip.left + 1) break
      if (text.right > clip.right + 1 || text.left < clip.left - 1) {
        report('words cut at the side', element)
        break
      }
    }
  }
  return problems
}

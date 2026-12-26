// A live page as it stands now, for a file to send: what is drawn and nothing
// else. Kore runs this in its own world, out of the page's reach, as the body
// of a function (LivePages/LivePageSnapshot.swift), and builds the file around
// what it returns.
//
// The page is copied, never touched. A copy is made of kinds, places and
// words: no script, no link, no mark. An attribute comes along only if a page
// may be drawn with it, and one of the page's own only if its style names it.
// Words come along only as far as they are drawn: cut where the page cuts
// them, and gone where it hides them. What scrolls is not hidden.
//
// Takes `title` and `line`, the page's name and what Kore writes under it, the
// theme's declarations in `light` and in `dark`, and which one it is in now.
const FAR = 1e9
const NONE = { left: -FAR, top: -FAR, right: FAR, bottom: FAR }
const SKIPPED = new Set(
  'script template noscript style link meta title base desc metadata datalist source track param'.split(
    ' ',
  ),
)
/** Drawn by something a file does not have, or that could be anything. */
const FOREIGN = new Set('iframe object embed video audio portal fencedframe'.split(' '))
/** In a picture's store, drawn only where they are used. */
const STORED = 'defs, symbol, clipPath, mask, marker, pattern, linearGradient, radialGradient'
const KEPT = new Set(
  'dir lang width height colspan rowspan span start reversed type open size cols rows wrap min max low high optimum'.split(
    ' ',
  ),
)
const NEVER =
  /^(on.*|(xlink:)?href|src|srcset|srcdoc|action|formaction|ping|target|data|poster|nonce|slot|is|style|class|id|contenteditable|autofocus|tabindex|name|value|checked|selected|popover.*|inert)$/
const SVG = 'http://www.w3.org/2000/svg'

const sheets = [...document.styleSheets, ...document.adoptedStyleSheets]
const css = sheets
  .flatMap((sheet) => {
    try {
      if (sheet.disabled) return []
      const rules = [...sheet.cssRules].map((rule) => rule.cssText).join('\n')
      return sheet.media.length ? `@media ${sheet.media.mediaText} {\n${rules}\n}` : rules
    } catch {
      return []
    }
  })
  .join('\n')
const named = new Set(
  [...css.matchAll(/\[\s*([\w-]+)|attr\(\s*([\w-]+)/g)].map((match) => match[1] ?? match[2]),
)
const styled = (mark, word) => css.includes(mark + CSS.escape(word))
/** Values the style tells apart, as in `[data-state=open]`. */
const asked = new Set(
  [...css.matchAll(/\[\s*[\w-]+\s*[~|^$*]?=\s*["']?([^"'\]]*?)["']?\s*(?:[is]\s*)?\]/g)].map((match) => match[1]),
)

const made = document.implementation.createHTMLDocument('')
const graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' })
const within = (value, from, to) => value >= from && value <= to
const cut = (a, b) => ({
  left: Math.max(a.left, b.left),
  top: Math.max(a.top, b.top),
  right: Math.min(a.right, b.right),
  bottom: Math.min(a.bottom, b.bottom),
})
const isOut = (box, clip) =>
  clip.right <= clip.left ||
  clip.bottom <= clip.top ||
  box.right <= clip.left ||
  box.left >= clip.right ||
  box.bottom <= clip.top ||
  box.top >= clip.bottom
const isClear = (color) => /^(transparent|rgba?\(.*[,/]\s*0(\.0+)?%?\s*\)|color\(.*\/\s*0(\.0+)?%?\s*\))$/.test(color)
/** Drawn at all, as far as a style says so of a whole element. */
const isFaint = (look) =>
  look.opacity < 0.02 ||
  /opacity\(0(\.0\d*)?%?\)/.test(look.filter) ||
  /^(inset\((5\d|[6-9]\d|100)(\.\d+)?%\)|(circle|ellipse)\(0)/.test(look.clipPath) ||
  (look.position !== 'static' && /^rect\((0px|1px)(,? (0px|1px)){3}\)$/.test(look.clip))
const hides = (overflow) => overflow === 'hidden' || overflow === 'clip'
const scrolls = (overflow) => overflow === 'auto' || overflow === 'scroll'

// MARK: Words

/** The part of a text that is drawn inside `clip`, with `…` where it is cut. */
function words(node, clip) {
  const text = node.data,
    range = document.createRange()
  if (!text.trim()) return text
  const box = (from, to) => {
    range.setStart(node, from)
    range.setEnd(node, to)
    return [...range.getClientRects()].filter((rect) => rect.width > 0)
  }
  // A line taller than its box is still read: its middle tells.
  const isIn = (rect) =>
    within((rect.top + rect.bottom) / 2, clip.top, clip.bottom) &&
    within((rect.left + rect.right) / 2, clip.left, clip.right)
  const isWhole = (rect) =>
    isIn(rect) && rect.left >= clip.left - 1 && rect.right <= clip.right + 1
  const all = box(0, text.length)
  if (!all.length) return ''
  if (all.every(isWhole)) return text
  let kept = '',
    end = 0
  for (const { 0: word, index } of text.matchAll(/\s*\S+\s*/g)) {
    const rects = box(index, index + word.length)
    if (rects.length && rects.every(isWhole)) kept += word
    else if (rects.some((rect) => !isOut(rect, clip))) {
      for (const { segment, index: at } of graphemes.segment(word)) {
        const from = index + at,
          parts = box(from, from + segment.length)
        if (parts.some(isIn) || (!parts.length && kept && end === from)) {
          kept += segment
          end = from + segment.length
        }
      }
      continue
    } else continue
    end = index + word.length
  }
  if (!kept.trim()) return ''
  if (!text.slice(end).trim()) return kept
  // The page's own `…` lies over the last letters.
  const letters = [...graphemes.segment(kept.trimEnd())].map((part) => part.segment)
  return letters.slice(0, Math.max(1, letters.length - 2)).join('').trimEnd() + '…'
}

// MARK: Things

/** A note's path is in many a name a page gives: the file has names of its own. */
const ids = new Map()
const id = (name) => {
  if (styled('#', name)) return name
  if (!ids.has(name)) ids.set(name, `k${ids.size + 1}`)
  return ids.get(name)
}
const pointed = (value) =>
  value.replace(/url\((["']?)#(.+?)\1\)/g, (_, quote, name) => `url(#${id(name)})`)

/**
 * What a value of the page's own is in the file: itself where it is drawn or
 * told apart, nothing where the style only asks whether it is there.
 */
function own(element, name, value) {
  if (asked.has(value)) return value
  const isDrawn = ['::before', '::after'].some((part) => {
    const { content } = getComputedStyle(element, part)
    return content.includes(`attr(${name}`) || (value.length > 1 && content.includes(value))
  })
  if (!isDrawn) return ''
  return isCut(element) ? '…' : value
}
const isCut = (element) =>
  hides(getComputedStyle(element).overflowX) && element.scrollWidth > element.clientWidth + 1

/** What `element` is drawn with, on its copy. */
function dress(element, copy, look) {
  const isPicture = element.namespaceURI === SVG
  for (const { name, value: given } of element.attributes) {
    const value = pointed(given)
    const isOwn = /^(data|aria)-/.test(name) || name === 'role' || name === 'title' || name === 'alt'
    if (NEVER.test(name) || value.includes('.md')) continue
    if (KEPT.has(name) || (isPicture && !isOwn)) copy.setAttribute(name, value)
    else if (named.has(name)) copy.setAttribute(name, own(element, name, value))
  }
  const classes = [...element.classList].filter((word) => styled('.', word))
  if (classes.length) copy.setAttribute('class', classes.join(' '))
  if (element.id && (isPicture || styled('#', element.id))) copy.id = id(element.id)
  if (element.getAttribute('style')) {
    copy.setAttribute('style', pointed(element.getAttribute('style')))
    for (const name of [...copy.style]) {
      const value = copy.style.getPropertyValue(name)
      const isWords = name.startsWith('--') && /["']/.test(value) && !css.includes(`var(${name}`)
      if (name.startsWith('--kore-') || isWords || value.includes('.md')) copy.style.removeProperty(name)
      else if (name.startsWith('--') && /["']/.test(value) && isCut(element)) copy.style.setProperty(name, '"…"')
    }
  }
  const link = element.getAttribute('href') ?? element.getAttribute('xlink:href')
  if (isPicture && link && /^(#|data:image\/)/.test(link)) copy.setAttribute('href', link.startsWith('#') ? '#' + id(link.slice(1)) : link)
  else if (link != null) {
    // It looks like the link it was.
    copy.style.textDecorationLine = look.textDecorationLine
    copy.style.cursor = 'auto'
  }
}

/** An empty box where something was that is not in the file. */
function shell(element, box, look) {
  const copy = made.createElement(
    /^(td|th|tr|li|tbody|thead)$/.test(element.localName) ? element.localName : 'div',
  )
  Object.assign(copy.style, {
    position: look.position,
    display: look.display.startsWith('inline') ? 'inline-block' : look.display,
    boxSizing: 'border-box',
    flex: 'none',
    width: box.width + 'px',
    height: box.height + 'px',
    margin: look.margin,
    gridArea: look.gridArea,
    visibility: 'hidden',
  })
  return copy
}

/** Pixels, as a picture that is part of the file. */
function pixels(element, box, look) {
  const copy = made.createElement('img')
  let source = element.currentSrc || element.src || ''
  if (!source.startsWith('data:image/')) {
    try {
      let canvas = element
      if (element.localName !== 'canvas') {
        canvas = document.createElement('canvas')
        canvas.width = element.naturalWidth
        canvas.height = element.naturalHeight
        canvas.getContext('2d').drawImage(element, 0, 0)
      }
      source = canvas.toDataURL()
    } catch {
      return shell(element, box, look)
    }
  }
  dress(element, copy, look)
  copy.setAttribute('src', source)
  copy.setAttribute('alt', '')
  if (element.localName === 'canvas') {
    Object.assign(copy.style, { width: box.width + 'px', height: box.height + 'px' })
    copy.style.display = look.display
  }
  return copy
}

const pen = document.createElement('canvas').getContext('2d')
/** What is seen of a field's words, that go on past its end. */
function seen(value, element, look) {
  pen.font = look.font
  const room = element.clientWidth - parseFloat(look.paddingLeft) - parseFloat(look.paddingRight)
  if (!value || pen.measureText(value).width <= room + 2) return value
  const letters = [...graphemes.segment(value)].map((part) => part.segment)
  while (letters.length > 1 && pen.measureText(letters.join('') + '…').width > room) letters.pop()
  return letters.join('') + '…'
}

/** A field with what is in it, that takes no more. */
function field(element, copy, look) {
  const kind = element.localName
  copy.style.pointerEvents = 'none'
  copy.setAttribute('tabindex', '-1')
  if (kind === 'select') {
    const option = made.createElement('option')
    option.textContent = element.selectedOptions[0]?.label ?? ''
    copy.append(option)
  } else if (kind === 'textarea') copy.textContent = element.value
  else if (/^(checkbox|radio)$/.test(element.type)) copy.toggleAttribute('checked', element.checked)
  else if (element.type !== 'password') copy.setAttribute('value', seen(element.value, element, look))
  if (!element.value && element.placeholder) copy.setAttribute('placeholder', element.placeholder)
}

/** Kinds and shapes of a picture's store, and no words. */
function stored(element) {
  const copy = made.importNode(element, true)
  for (const part of [copy, ...copy.querySelectorAll('*')]) {
    if (SKIPPED.has(part.localName) || /^(text|foreignObject)$/.test(part.localName)) {
      part.remove()
      continue
    }
    for (const note of [...part.childNodes]) if (note.nodeType === Node.COMMENT_NODE) note.remove()
    for (const { name, value: given } of [...part.attributes]) {
      const value = pointed(given)
      if (name === 'id') part.id = id(given)
      else if (/href$/.test(name) && value.startsWith('#')) part.setAttribute(name, '#' + id(value.slice(1)))
      else if (/^(on|data-|aria-)/.test(name) || value.includes('.md') || (/href$/.test(name) && !value.startsWith('data:image/')))
        part.removeAttribute(name)
      else part.setAttribute(name, value)
    }
  }
  return copy
}

// MARK: The walk

/** The boxes that scroll and those around them, each with the ways it does: on paper they are as large as what they hold. */
const long = new Map()
const unroll = (element, way) => {
  for (let up = element; up; up = up.parentElement) long.set(up, new Set(long.get(up)).add(way))
}

/** Where something was that is not drawn: whoever is counted by the style still is. */
const absent = (element) => {
  if (element.namespaceURI === SVG) return null
  const copy = made.createElement(SKIPPED.has(element.localName) ? 'template' : element.localName)
  copy.style.display = 'none'
  return copy
}

/**
 * `clips`: where something is still seen, by how it is placed (`flow`, or out
 * of it: `free` and `fixed`).
 */
function walk(element, clips) {
  if (SKIPPED.has(element.localName)) return absent(element)
  const look = getComputedStyle(element)
  const isPicture = element.namespaceURI === SVG
  if (isPicture && (element.matches(STORED) || (look.display === 'none' && element.querySelector(STORED))))
    return stored(element)
  const hasNoBox = look.display === 'contents'
  if (look.display === 'none' || (!hasNoBox && element.checkVisibility?.() === false)) return absent(element)

  const box = element.getBoundingClientRect()
  const isFree = look.position === 'absolute' || look.position === 'fixed'
  const clip = look.position === 'fixed' ? clips.fixed : isFree ? clips.free : clips.flow
  if ((!hasNoBox && isFaint(look)) || FOREIGN.has(element.localName))
    return isFree || isPicture ? absent(element) : shell(element, box, look)
  const isGone = !hasNoBox && box.width * box.height > 0 && isOut(box, clip)
  if (/^(img|canvas)$/.test(element.localName))
    return isGone || look.visibility !== 'visible' ? shell(element, box, look) : pixels(element, box, look)

  const copy = made.importNode(element, false)
  for (const { name } of [...copy.attributes]) copy.removeAttribute(name)
  dress(element, copy, look)
  if (/^(input|select|textarea)$/.test(element.localName)) {
    if (isGone || look.visibility !== 'visible') return shell(element, box, look)
    field(element, copy, look)
    return copy
  }

  const isRoot = element === document.body
  let flow = clip
  if (!isRoot && !hasNoBox) {
    const inner = {
      left: box.left + element.clientLeft,
      top: box.top + element.clientTop,
      right: box.left + element.clientLeft + element.clientWidth,
      bottom: box.top + element.clientTop + element.clientHeight,
    }
    // An inline box has no inside of its own to measure.
    const edge = element.clientWidth || element.clientHeight || look.display !== 'inline' ? inner : box
    if (hides(look.overflowX)) flow = cut(flow, { ...NONE, left: edge.left, right: edge.right })
    if (hides(look.overflowY)) flow = cut(flow, { ...NONE, top: edge.top, bottom: edge.bottom })
    // One that has nothing to scroll is cut like any other box around it.
    if (!isGone && scrolls(look.overflowX) && element.scrollWidth > element.clientWidth + 1) {
      flow = { ...flow, left: -FAR, right: FAR }
      unroll(element, 'x')
    }
    if (!isGone && scrolls(look.overflowY) && element.scrollHeight > element.clientHeight + 1) {
      flow = { ...flow, top: -FAR, bottom: FAR }
      unroll(element, 'y')
    }
  }
  const holdsAll = look.transform !== 'none' || look.filter !== 'none' || look.perspective !== 'none'
  const inside = {
    flow,
    free: holdsAll || look.position !== 'static' ? flow : clips.free,
    fixed: holdsAll ? flow : clips.fixed,
  }
  let isDrawn = !isGone,
    isMute = false
  const isShown = look.visibility === 'visible'
  const isWritten =
    isShown &&
    look.contentVisibility !== 'hidden' &&
    (!isClear(look.webkitTextFillColor) || look.webkitBackgroundClip === 'text')
  const isClosed = element.localName === 'details' && !element.open
  for (const child of element.childNodes) {
    if (isClosed && child !== element.querySelector(':scope > summary')) continue
    let next = null
    if (child.nodeType === Node.TEXT_NODE) {
      const text = isWritten ? words(child, flow) : ''
      if (text) next = made.createTextNode(text)
      else if (!isWritten && child.data.trim()) isMute = true
      if (text.trim()) isDrawn = true
    } else if (child.nodeType === Node.ELEMENT_NODE) {
      next = walk(child, inside)
      if (next && next.style?.visibility !== 'hidden' && next.style?.display !== 'none') isDrawn = true
    }
    if (!next) continue
    copy.append(next)
    // What it scrolled away by script stays away.
    if (next.style && hides(look.overflowX) && element.scrollLeft)
      next.style.marginLeft ||= next === copy.firstElementChild ? `-${element.scrollLeft}px` : ''
    if (next.style && hides(look.overflowY) && element.scrollTop)
      next.style.marginTop ||= next === copy.firstElementChild ? `-${element.scrollTop}px` : ''
  }
  if (!isDrawn && !isRoot) return isPicture || isFree ? absent(element) : shell(element, box, look)
  if (!isShown && !isRoot) copy.style.visibility = 'hidden'
  // Its words are not in the file, and their room is.
  if (isMute && !isPicture && !isGone)
    Object.assign(copy.style, {
      ...(look.display === 'inline' && { display: 'inline-block' }),
      boxSizing: 'border-box',
      minWidth: box.width + 'px',
      minHeight: box.height + 'px',
    })
  copies.set(element, copy)
  return copy
}

const copies = new Map()
const root = document.documentElement,
  around = [getComputedStyle(root), getComputedStyle(document.body)]
// Nothing lies before the page's start, nor past its end where it does not scroll.
const page = {
  left: -scrollX,
  top: -scrollY,
  right: around.some((look) => hides(look.overflowX)) ? root.clientWidth : FAR,
  bottom: around.some((look) => hides(look.overflowY)) ? innerHeight : FAR,
}
const seenNow = { left: 0, top: 0, right: innerWidth, bottom: innerHeight }
const body = walk(document.body, { flow: page, free: page, fixed: seenNow })
for (const [element, ways] of long) copies.get(element)?.setAttribute('data-long', [...ways].join(' '))

/**
 * Kore's line, at the foot of the page's own column: drawn by the style, so
 * that nothing in the page is counted or laid out in another way for it.
 */
function foot() {
  let column = document.body,
    look = around[1],
    side = 0,
    below = 0,
    most = Infinity,
    isInMiddle = false
  for (;;) {
    const inset = ['Left', 'Right'].map((edge) => parseFloat(look['padding' + edge]) + parseFloat(look[`border${edge}Width`]))
    const width = parseFloat(look.maxWidth)
    if (width) most = Math.min(most, look.boxSizing === 'border-box' ? width - inset[0] - inset[1] : width)
    const box = column.getBoundingClientRect(),
      parent = column.parentElement.getBoundingClientRect()
    if (width && Math.abs(box.left - parent.left - (parent.right - box.right)) < 2) isInMiddle = true
    side += inset[0]
    below += parseFloat(look.paddingBottom) + parseFloat(look.borderBottomWidth)
    const parts = [...column.childNodes].filter((part) =>
      part.nodeType === Node.ELEMENT_NODE ? part.getClientRects().length : part.data?.trim() && part.nodeType === Node.TEXT_NODE,
    )
    if (parts.length !== 1 || !/^(main|div|section|article)$/.test(parts[0].localName)) break
    const inner = getComputedStyle(parts[0])
    if (!/^(block|flow-root)$/.test(inner.display) || scrolls(inner.overflowY)) break
    side += parseFloat(inner.marginLeft) > 0 && !isInMiddle && !parseFloat(inner.maxWidth) ? parseFloat(inner.marginLeft) : 0
    column = parts[0]
    look = inner
  }
  side ||= 16
  const words = line.replace(/["\\\n<]/g, (letter) => `\\${letter.charCodeAt(0).toString(16)} `)
  const width = most < Infinity ? `max-width:${most + 2 * side}px;` : ''
  return (
    `:root:root::after{content:"${words}";display:block;box-sizing:border-box;${width}` +
    `margin:${6 - below}px ${isInMiddle ? 'auto' : 0} 0;padding:0 ${side}px ${Math.max(below, 16)}px;` +
    'font:400 calc(var(--kore-size)*.77)/1.5 var(--kore-font);color:var(--kore-text-secondary);text-align:start}'
  )
}

const html = made.createElement('html')
dress(root, html, around[0])
html.style.removeProperty('color-scheme')
html.append(body)
// Nothing in a style ends it, nor in a title.
const style = css.replaceAll('<', '\\3c ')
const still =
  '*,::before,::after{animation-duration:0s!important;animation-delay:0s!important;animation-iteration-count:1!important;animation-timeline:auto!important;transition:none!important}' +
  'button,[role=button]{cursor:auto}' +
  // A page as tall as its window, that lets nothing out, gives way for the line.
  (page.bottom < FAR ? ':root:root{overflow:auto!important;height:auto!important}:root:root>body{overflow:visible!important}' : '') +
  foot()
const file = (colors) => {
  const head = made.createElement('head')
  const add = (name, attributes, text = '') => {
    const part = made.createElement(name)
    for (const [key, value] of Object.entries(attributes)) part.setAttribute(key, value)
    part.textContent = text
    head.append(part)
  }
  add('meta', { charset: 'utf-8' })
  // Before anything it speaks of: the file calls nobody, wherever it is opened.
  add('meta', {
    'http-equiv': 'Content-Security-Policy',
    content: "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none'",
  })
  add('meta', { name: 'viewport', content: 'width=device-width, initial-scale=1' })
  add('title', {}, title)
  add('style', {}, style + '\n' + colors + still)
  const whole = html.cloneNode(true)
  whole.prepend(head)
  return '<!doctype html>\n' + whole.outerHTML
}
return {
  /** For any screen, in the colours of whoever reads it. */
  web: file(`:root{${light}}@media(prefers-color-scheme:dark){:root{${dark}}}`),
  /** For one long sheet, laid out as the page is now: nothing in it scrolls. */
  sheet: file(
    `:root{${isDark ? dark : light}}[data-long]{overflow:visible!important}[data-long~=y]{height:auto!important;max-height:none!important}`,
  ),
  width: root.clientWidth,
  height: innerHeight,
}

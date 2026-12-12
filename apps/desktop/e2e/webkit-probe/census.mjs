// Temporary probe: what the page itself does while a note scrolls (which elements scroll, mutate, animate, get hovered).
import { webkit, chromium, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
const TARGETS = (process.env.TARGETS ?? 'long,work120').split(',')
const DY = Number(process.env.DY ?? 60),
  STEPS = Number(process.env.STEPS ?? 300),
  INTERVAL = Number(process.env.INTERVAL ?? 8)
const CARET = process.env.CARET === '1'
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const HOSTS = [
  'Input/Readwise/Articles/Galhanlo Kelbrami Voice Fenzeti Chozeka 375.md',
  'Input/Readwise/Articles/Growth Rosfenlo Kelruka Growth Rupello 324.md',
  'Input/Readwise/Articles/Outcome Tortimi Marmicho Agent Lokalo 399.md',
]
const PATHS = {
  short: 'Input/Readwise/Articles/Velocity Chochomi Samika Norruka Martorti 250.md',
  long: 'Input/Readwise/Books/The Long Import.md',
  work120: HOSTS[0],
  work30: HOSTS[1],
  prose120: HOSTS[2],
}
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage()
page.setDefaultTimeout(180000)
await openVault(page)
await page.evaluate(
  (notes) => {
    for (const n of notes) window.__koreDev.files.write(n.path, n.text)
  },
  SYNTH.map((n, i) => ({ path: HOSTS[i], text: n.text })),
)
await sleep(3000)
for (const name of TARGETS) {
  const path = PATHS[name]
  await page.evaluate(
    (p) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`),
    path,
  )
  await page.waitForFunction(
    (p) => {
      const tab = [...document.querySelectorAll('[role="tab"]')].find(
        (t) => t.getAttribute('data-tab-key') === `note:${p}`,
      )
      const pm = document.querySelector(
        '.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface',
      )
      return tab?.getAttribute('aria-selected') === 'true' && pm !== null && pm.children.length > 3
    },
    path,
    { timeout: 120000, polling: 100 },
  )
  await settled(page, 1500)
  await sleep(2500)
  const info = await page.evaluate(() => {
    const surface = document.querySelector('[data-page-surface]') ?? document.body
    const box = surface.getBoundingClientRect()
    let sc = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
    while (
      sc &&
      !(sc.scrollHeight > sc.clientHeight + 4 && /auto|scroll/.test(getComputedStyle(sc).overflowY))
    )
      sc = sc.parentElement
    window.__sc = sc
    const r = sc.getBoundingClientRect()
    const text = [...sc.querySelectorAll('.ProseMirror p')].find((p) => {
      const b = p.getBoundingClientRect()
      return (
        b.top > r.top + 80 && b.bottom < r.bottom - 80 && b.width > 40 && p.textContent.length > 20
      )
    })
    const tb = text?.getBoundingClientRect()
    return {
      x: r.left + r.width / 2,
      y: r.top + r.height / 2,
      caretAt: tb ? { x: tb.left + 2, y: tb.top + 8 } : null,
    }
  })
  if (CARET && info.caretAt) {
    await page.mouse.click(info.caretAt.x, info.caretAt.y)
    await sleep(600)
  }
  await page.mouse.move(info.x, info.y)
  await sleep(500)
  await page.evaluate(() => {
    const desc = (el) => {
      if (!(el instanceof Element))
        return el === document
          ? '#document'
          : el === window
            ? '#window'
            : String(el?.nodeName ?? el)
      const cls = String(el.getAttribute('class') ?? '')
        .split(/\s+/)
        .filter(Boolean)
        .slice(0, 4)
        .join('.')
      const role = el.getAttribute('role')
      const test = el.getAttribute('data-testid') ?? el.getAttribute('data-slot')
      const inEditor = el.closest('.ProseMirror') ? 'pm ' : ''
      return `${inEditor}${el.tagName.toLowerCase()}${el.id ? `#${el.id}` : ''}${cls ? `.${cls}` : ''}${role ? `[role=${role}]` : ''}${test ? `[${test}]` : ''}`.slice(
        0,
        110,
      )
    }
    const bump = (map, key) => map.set(key, (map.get(key) ?? 0) + 1)
    const c = (window.__census = {
      scroll: new Map(),
      attr: new Map(),
      child: new Map(),
      text: new Map(),
      trans: new Map(),
      hover: new Map(),
      frames: 0,
      on: true,
    })
    const tick = () => {
      if (!c.on) return
      c.frames++
      requestAnimationFrame(tick)
    }
    requestAnimationFrame(tick)
    window.addEventListener(
      'scroll',
      (e) => {
        if (c.on) bump(c.scroll, desc(e.target))
      },
      { capture: true, passive: true },
    )
    for (const type of ['transitionrun', 'animationstart'])
      window.addEventListener(
        type,
        (e) => {
          if (c.on)
            bump(c.trans, `${type} ${e.propertyName ?? e.animationName} on ${desc(e.target)}`)
        },
        { capture: true, passive: true },
      )
    for (const type of ['pointerover', 'mouseover', 'mouseenter', 'pointermove', 'mousemove'])
      window.addEventListener(
        type,
        (e) => {
          if (c.on) bump(c.hover, type)
        },
        { capture: true, passive: true },
      )
    c.observer = new MutationObserver((list) => {
      if (!c.on) return
      for (const m of list) {
        if (m.type === 'attributes') bump(c.attr, `${m.attributeName} on ${desc(m.target)}`)
        else if (m.type === 'childList')
          bump(
            c.child,
            `+${m.addedNodes.length} -${m.removedNodes.length} in ${desc(m.target)}${m.addedNodes[0] instanceof Element ? ` (${desc(m.addedNodes[0])})` : ''}`,
          )
        else bump(c.text, desc(m.target.parentElement))
      }
    })
    c.observer.observe(document.documentElement, {
      subtree: true,
      attributes: true,
      childList: true,
      characterData: true,
    })
  })
  for (const dir of [1, -1]) {
    for (let i = 0; i < STEPS; i++) {
      const a = performance.now()
      await page.mouse.wheel(0, DY * dir)
      const w = INTERVAL - (performance.now() - a)
      if (w > 0) await sleep(w)
    }
    await sleep(400)
  }
  const out = await page.evaluate(() => {
    const c = window.__census
    c.on = false
    c.observer.disconnect()
    const top = (m, n = 14) => [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, n)
    return {
      frames: c.frames,
      scroll: top(c.scroll),
      attr: top(c.attr, 24),
      child: top(c.child),
      text: top(c.text, 6),
      trans: top(c.trans),
      hover: top(c.hover),
    }
  })
  console.log(
    `\n######## ${name}${CARET ? ' (caret in the note)' : ''} on ${ENGINE}: ${out.frames} frames, ${STEPS * 2} wheel steps`,
  )
  for (const [title, rows] of [
    ['scroll events by target', out.scroll],
    ['attribute changes', out.attr],
    ['nodes added/removed', out.child],
    ['text changes', out.text],
    ['transitions/animations started', out.trans],
    ['hover events', out.hover],
  ]) {
    console.log(`  ${title}:`)
    for (const [key, n] of rows) console.log(`     ${String(n).padStart(6)}  ${key}`)
  }
}
await browser.close()

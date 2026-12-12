// Temporary probe: does a note left in the background (warm, hidden) keep working once a second?
import { webkit, chromium, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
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
const ORDER = (process.env.ORDER ?? 'work120,long,prose120,short').split(',')
const HOVER = process.env.HOVER !== '0' // rest the pointer on the text of each note before leaving it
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
await page.evaluate(() => {
  const log = (window.__poll = {
    timers: [],
    rects: { hidden: 0, hiddenMs: 0, visible: 0, visibleMs: 0 },
    on: false,
  })
  const origTimeout = window.setTimeout
  window.setTimeout = (fn, ms, ...rest) =>
    origTimeout(
      typeof fn !== 'function'
        ? fn
        : (...args) => {
            if (!log.on || ms !== 1000) return fn(...args)
            const t = performance.now()
            try {
              return fn(...args)
            } finally {
              log.timers.push(+(performance.now() - t).toFixed(1))
            }
          },
      ms,
      ...rest,
    )
  const origRect = Element.prototype.getBoundingClientRect
  Element.prototype.getBoundingClientRect = function () {
    if (!log.on) return origRect.call(this)
    const hidden = this.closest('.kore-warm-note') !== null
    const t = performance.now()
    const r = origRect.call(this)
    const d = performance.now() - t
    if (hidden) {
      log.rects.hidden++
      log.rects.hiddenMs += d
    } else {
      log.rects.visible++
      log.rects.visibleMs += d
    }
    return r
  }
})
async function open(name) {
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
  await settled(page, 1200)
  await sleep(1500)
}
async function restOnText() {
  const at = await page.evaluate(() => {
    const pm = document.querySelector(
      '.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface',
    )
    const sc = pm.closest('.overflow-auto')
    const r = sc.getBoundingClientRect()
    const text = [...pm.querySelectorAll('p')].find((p) => {
      const b = p.getBoundingClientRect()
      return (
        b.top > r.top + 120 &&
        b.bottom < r.bottom - 120 &&
        b.width > 40 &&
        p.textContent.length > 20
      )
    })
    const b = text.getBoundingClientRect()
    return { x: b.left + 40, y: b.top + 8 }
  })
  await page.mouse.move(at.x - 30, at.y - 30)
  await page.mouse.move(at.x - 10, at.y - 5, { steps: 4 })
  await page.mouse.move(at.x, at.y, { steps: 4 })
  await sleep(600)
}
async function measure(label, ms = 6000, scroll = false) {
  await page.evaluate(() => {
    const l = window.__poll
    l.timers = []
    l.rects = { hidden: 0, hiddenMs: 0, visible: 0, visibleMs: 0 }
    l.on = true
  })
  if (scroll) {
    const end = Date.now() + ms
    while (Date.now() < end) {
      await page.mouse.wheel(0, 60)
      await sleep(8)
    }
  } else await sleep(ms)
  const out = await page.evaluate(() => {
    const l = window.__poll
    l.on = false
    return {
      timers: l.timers,
      rects: l.rects,
      warm: document.querySelectorAll('.kore-warm-note').length,
      handles: [...document.querySelectorAll('prosekit-block-handle-positioner')].map(
        (el) =>
          `${el.closest('.kore-warm-note') ? 'hidden' : 'shown'}:${el.getAttribute('data-state')}`,
      ),
    }
  })
  const sum = out.timers.reduce((a, b) => a + b, 0)
  console.log(
    `${label}: ${out.warm} notes in the background | 1 s timers fired ${out.timers.length} in ${(ms / 1000).toFixed(0)} s, ${sum.toFixed(0)} ms in total, worst ${Math.max(0, ...out.timers)} ms | rect reads inside hidden notes ${out.rects.hidden} (${out.rects.hiddenMs.toFixed(0)} ms), inside the visible page ${out.rects.visible} (${out.rects.visibleMs.toFixed(0)} ms) | block handles ${out.handles.join(' ')}`,
  )
}
for (const [i, name] of ORDER.entries()) {
  await open(name)
  if (i === 0) await measure(`only ${name} open, pointer not on it yet`)
  if (HOVER) await restOnText()
  await measure(`${name} on screen, pointer resting on its text`)
}
await measure(`last note on screen, scrolling it`, 6000, true)
await browser.close()

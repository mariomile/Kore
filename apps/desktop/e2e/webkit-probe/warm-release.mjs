// Temporary probe: what the engine tells a note when it goes to the background, and whether a synthetic "pointer left" stops its polling.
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
}
const handles = () =>
  page.evaluate(() =>
    [...document.querySelectorAll('prosekit-block-handle-positioner')]
      .map(
        (el) =>
          `${el.closest('.kore-warm-note') ? 'hidden' : 'shown'}:${el.getAttribute('data-state')}`,
      )
      .join(' '),
  )
await open('work120')
await sleep(1500)
const at = await page.evaluate(() => {
  const pm = document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface')
  const sc = pm.closest('.overflow-auto')
  const r = sc.getBoundingClientRect()
  const text = [...pm.querySelectorAll('p')].find((p) => {
    const b = p.getBoundingClientRect()
    return (
      b.top > r.top + 120 && b.bottom < r.bottom - 120 && b.width > 40 && p.textContent.length > 20
    )
  })
  const b = text.getBoundingClientRect()
  window.__seen = []
  window.__pmA = pm
  for (const type of [
    'pointerout',
    'pointerleave',
    'mouseout',
    'mouseleave',
    'pointerover',
    'mouseover',
    'pointermove',
    'mousemove',
  ])
    pm.addEventListener(
      type,
      (e) =>
        window.__seen.push(`${type}${e.isTrusted ? '' : '(synthetic)'}@${e.clientX},${e.clientY}`),
      { capture: true },
    )
  return { x: b.left + 40, y: b.top + 8 }
})
await page.mouse.move(at.x - 30, at.y - 30)
await page.mouse.move(at.x, at.y, { steps: 6 })
await sleep(700)
console.log('pointer resting on the first note:', await handles())
await page.evaluate((mode) => {
  window.__seen.length = 0
  const wrapper = window.__pmA.closest('.kore-swipe-page')
  const leave = () => {
    const t = performance.now()
    const init = {
      bubbles: true,
      cancelable: true,
      clientX: -1,
      clientY: -1,
      screenX: -1,
      screenY: -1,
      relatedTarget: null,
    }
    window.__pmA.dispatchEvent(new PointerEvent('pointerout', { ...init, pointerType: 'mouse' }))
    window.__pmA.dispatchEvent(new MouseEvent('mouseout', init))
    window.__atHide = +(performance.now() - t).toFixed(1)
  }
  if (mode === 'none') return
  const mo = new MutationObserver(() => {
    if (wrapper.classList.contains('kore-warm-note')) {
      mo.disconnect()
      if (mode === 'microtask') leave()
      else requestAnimationFrame(() => (mode === 'raf' ? leave() : requestAnimationFrame(leave)))
    }
  })
  mo.observe(wrapper, { attributes: true, attributeFilter: ['class'] })
}, process.env.MODE ?? 'none')
await open('long')
await sleep(2500)
console.log(
  `after opening another note (pointer never moved), leave sent ${process.env.MODE ?? 'never'} took ${await page.evaluate(() => window.__atHide)} ms:`,
  await handles(),
)
console.log(
  '   events the hidden note received since:',
  JSON.stringify(await page.evaluate(() => window.__seen)),
)
const cost = await page.evaluate(() => {
  const t = performance.now()
  const init = {
    bubbles: true,
    cancelable: true,
    clientX: -1,
    clientY: -1,
    screenX: -1,
    screenY: -1,
    relatedTarget: null,
  }
  window.__pmA.dispatchEvent(new PointerEvent('pointerout', { ...init, pointerType: 'mouse' }))
  window.__pmA.dispatchEvent(new MouseEvent('mouseout', init))
  return +(performance.now() - t).toFixed(1)
})
await sleep(1500)
console.log(
  `synthetic "pointer left" on the hidden note took ${cost} ms; handles now:`,
  await handles(),
)
await browser.close()

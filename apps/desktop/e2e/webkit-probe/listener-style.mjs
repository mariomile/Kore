// Temporary probe: does adding or removing an event listener restyle the note under it?
import { chromium, webkit, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
const HOST = 'Input/Readwise/Articles/Galhanlo Kelbrami Voice Fenzeti Chozeka 375.md'
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage()
page.setDefaultTimeout(180000)
await openVault(page)
await page.evaluate(({ h, text }) => window.__koreDev.files.write(h, text), { h: HOST, text: SYNTH[0].text })
await page.evaluate((p) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`), HOST)
await page.waitForFunction(() => { const pm = document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface'); return pm !== null && pm.children.length > 3 }, undefined, { timeout: 120000, polling: 100 })
await settled(page, 1500)
await page.waitForTimeout(2500)
const out = await page.evaluate(() => {
  const pm = document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface')
  const probe = pm.lastElementChild
  const targets = { editor: pm, document, window, body: document.body }
  const types = ['pointerdown', 'pointerup', 'pointermove', 'mousedown', 'mousemove', 'click', 'wheel', 'touchstart', 'keydown', 'scroll', 'dragover']
  const fn = () => {}
  const flush = () => { const t = performance.now(); getComputedStyle(probe).color; void pm.offsetHeight; return performance.now() - t }
  const rows = []
  flush()
  rows.push({ what: 'baseline (nothing changed)', ms: +flush().toFixed(2) })
  // a known whole-document restyle, for scale
  document.documentElement.style.setProperty('--probe-x', '1'); rows.push({ what: 'scale: custom property on <html>', ms: +flush().toFixed(2) })
  document.documentElement.style.removeProperty('--probe-x'); flush()
  for (const [name, target] of Object.entries(targets)) {
    for (const type of types) {
      target.addEventListener(type, fn); const add = flush()
      target.removeEventListener(type, fn); const remove = flush()
      if (add > 1 || remove > 1) rows.push({ what: `${name} ${type}`, addMs: +add.toFixed(2), removeMs: +remove.toFixed(2) })
    }
  }
  return { nodes: pm.querySelectorAll('*').length, rows }
})
console.log(`${ENGINE}: editor nodes ${out.nodes}`)
for (const r of out.rows) console.log('  ', JSON.stringify(r))
console.log('   (listener types not listed cost under 1 ms to add and to remove)')
await browser.close()

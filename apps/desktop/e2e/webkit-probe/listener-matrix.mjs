// Temporary probe: which wheel listeners make WebKit restyle the note under them, and when.
import { chromium, webkit, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
const HOST = 'Input/Readwise/Articles/Galhanlo Kelbrami Voice Fenzeti Chozeka 375.md'
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage()
page.setDefaultTimeout(180000)
await openVault(page)
await page.evaluate(({ h, text }) => window.__koreDev.files.write(h, text), {
  h: HOST,
  text: SYNTH[0].text,
})
await page.evaluate((p) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`), HOST)
await page.waitForFunction(
  () => {
    const pm = document.querySelector(
      '.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface',
    )
    return pm !== null && pm.children.length > 3
  },
  undefined,
  { timeout: 120000, polling: 100 },
)
await settled(page, 1500)
await page.waitForTimeout(2500)
const out = await page.evaluate(() => {
  const pm = document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface')
  const probe = pm.lastElementChild
  const flush = () => {
    const t = performance.now()
    getComputedStyle(probe).color
    void pm.offsetHeight
    return +(performance.now() - t).toFixed(1)
  }
  const rows = []
  const step = (what, run) => {
    flush()
    run()
    rows.push({ what, ms: flush() })
  }
  const a = () => {},
    b = () => {},
    c = () => {},
    d = () => {},
    e = () => {}
  const P = { passive: true },
    N = { passive: false }
  step('baseline', () => {})
  step('window +passive (1st by the probe)', () => window.addEventListener('wheel', a, P))
  step('window +passive (2nd)', () => window.addEventListener('wheel', b, P))
  step('document +passive, window has one', () => document.addEventListener('wheel', c, P))
  step('editor +passive, window has one', () => pm.addEventListener('wheel', d, P))
  step('editor -passive', () => pm.removeEventListener('wheel', d, P))
  step('document +NON-passive (1st)', () => document.addEventListener('wheel', d, N))
  step('document +NON-passive (2nd)', () => document.addEventListener('wheel', e, N))
  step('document -NON-passive (one left)', () => document.removeEventListener('wheel', e, N))
  step('document -NON-passive (none left)', () => document.removeEventListener('wheel', d, N))
  step('document +NON-passive touchmove', () => document.addEventListener('touchmove', d, N))
  step('document -NON-passive touchmove', () => document.removeEventListener('touchmove', d, N))
  step('document +NON-passive touchstart', () => document.addEventListener('touchstart', d, N))
  step('document -NON-passive touchstart', () => document.removeEventListener('touchstart', d, N))
  step('editor +NON-passive', () => pm.addEventListener('wheel', d, N))
  step('editor -NON-passive', () => pm.removeEventListener('wheel', d, N))
  const side = document.querySelector('aside, nav') ?? document.body.firstElementChild
  step('unrelated small element +NON-passive', () => side.addEventListener('wheel', d, N))
  step('unrelated small element -NON-passive', () => side.removeEventListener('wheel', d, N))
  step('body attribute data-scroll-locked', () =>
    document.body.setAttribute('data-scroll-locked', '1'),
  )
  step('body attribute removed', () => document.body.removeAttribute('data-scroll-locked'))
  step('body pointer-events none', () => {
    document.body.style.pointerEvents = 'none'
  })
  step('body pointer-events restored', () => {
    document.body.style.pointerEvents = ''
  })
  step('window -passive (2nd)', () => window.removeEventListener('wheel', b, P))
  step('document -passive', () => document.removeEventListener('wheel', c, P))
  step('window -passive (1st by the probe)', () => window.removeEventListener('wheel', a, P))
  return { nodes: pm.querySelectorAll('*').length, rows }
})
console.log(`${ENGINE}: editor nodes ${out.nodes}`)
for (const r of out.rows) console.log(`   ${String(r.ms).padStart(7)} ms  ${r.what}`)
await browser.close()

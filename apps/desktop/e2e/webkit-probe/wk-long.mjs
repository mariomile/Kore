// TEMPORARY probe (never merged): where WebKit spends time on long notes,
// the freezes Mario's Mac log shows (scroll in 68k-char notes, long-note
// opens of 300-570 ms, typing p95 146 ms). Real macOS runner, no throttling.
import { profile, flatten } from './wkprof.mjs'
import { SYNTH } from './synth-notes.mjs'
import { webkit, chromium, openVault, settled } from './lib.mjs'
const CHROME = process.env.ENGINE === 'chromium'
const prof = CHROME ? async (fn) => { await fn(); return { records: [], samples: [] } } : profile

const TOP = Number(process.env.TOP ?? 16)
const FLAGS = process.env.FLAGS ?? ''
const browser = await (CHROME ? chromium.launch({ executablePath: '/opt/pw-browsers/chromium' }) : webkit.launch())
const context = await browser.newContext({ viewport: { width: 1440, height: 900 } })
const page = await context.newPage()
await page.addInitScript((f) => { window.__probeFlags = f }, FLAGS)
page.setDefaultTimeout(60000)
await openVault(page)

const short = (f) => `${f.name || '(anon)'} ${(f.url || '').split('/').pop().split('?')[0]}:${f.line}`
function report(label, { records, samples }, extra) {
  const flat = flatten(records)
  const tot = {}
  for (const r of flat) {
    const d = r.end - r.start
    if (d <= 0 || r.depth > 1) continue
    tot[r.type] ??= { n: 0, ms: 0, max: 0 }
    tot[r.type].n++; tot[r.type].ms += d; tot[r.type].max = Math.max(tot[r.type].max, d)
  }
  const self = new Map(), incl = new Map()
  for (const s of samples) {
    const fr = s.stackFrames
    if (!fr.length) continue
    const leaf = short(fr[0]); self.set(leaf, (self.get(leaf) ?? 0) + 1)
    const seen = new Set()
    for (const f of fr) { const k = short(f); if (seen.has(k)) continue; seen.add(k); incl.set(k, (incl.get(k) ?? 0) + 1) }
  }
  const top = (m) => [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, TOP).map(([k, v]) => `${String(v).padStart(5)}  ${k}`).join('\n')
  console.log(`\n################ ${label}`)
  console.log('page-side:', JSON.stringify(extra))
  console.log('timeline totals (ms):', Object.entries(tot).sort((a, b) => b[1].ms - a[1].ms).slice(0, 12).map(([k, v]) => `${k} ${v.ms.toFixed(0)} (n=${v.n}, max ${v.max.toFixed(0)})`).join(' | '))
  console.log(`JS samples: ${samples.length} (~ms)`)
  console.log('-- self:\n' + top(self))
  console.log('-- inclusive:\n' + top(incl))
}

const frameGaps = () => page.evaluate(() => {
  const fr = window.__nav.frames
  const gaps = []
  for (let i = 1; i < fr.length; i++) gaps.push(fr[i] - fr[i - 1])
  const over50 = gaps.filter((g) => g > 50)
  const sorted = [...gaps].sort((a, b) => a - b)
  return { frames: fr.length, p95: Math.round(sorted[Math.floor(sorted.length * 0.95)] ?? 0), over50: over50.length, worst: Math.round(Math.max(0, ...gaps)) }
})

// Mario's long notes are 30k-70k chars of headings, tables, code, tasks: two
// synthetic ones take the place of indexed articles (an unindexed file does not open by link).
const HOSTS = ['Input/Readwise/Articles/Galhanlo Kelbrami Voice Fenzeti Chozeka 375.md', 'Input/Readwise/Articles/Growth Rosfenlo Kelruka Growth Rupello 324.md']
await page.evaluate((notes) => { for (const n of notes) window.__koreDev.files.write(n.path, n.text) }, SYNTH.map((n, i) => ({ path: HOSTS[i], text: n.text })))
await page.waitForTimeout(4000); await settled(page)

// Notes by length: a normal one, two ~70k ones like Mario's, the huge import.
const sizes = await page.evaluate(() => window.__koreDev.files.list()
  .map((m) => m.path).filter((p) => p.endsWith('.md'))
  .map((p) => ({ p, n: String(window.__koreDev.files.read(p)).length })))
sizes.sort((a, b) => a.n - b.n)
const pick = (target) => sizes.reduce((best, s) => (Math.abs(s.n - target) < Math.abs(best.n - target) ? s : best))
const pickN = (target, n) => [...sizes].sort((a, b) => Math.abs(a.n - target) - Math.abs(b.n - target)).slice(0, n)
const synth = HOSTS.map((p) => sizes.find((s) => s.p === p))
const targets = [pick(4000), ...synth, sizes.at(-1)]
const openSets = process.env.OPENS_ONLY ? [[synth[1]], [sizes.at(-1)]] : [pickN(4000, 3), pickN(14000, 3), [synth[0]], [synth[1]], [sizes.at(-1)]]
console.log('notes:', JSON.stringify(targets))

const open = (p) => page.evaluate(async (path) => {
  const start = performance.now()
  window.__koreDev.openLink(`kore://note/${encodeURIComponent(path)}`)
  const name = path.split('/').pop().replace(/\.md$/, '')
  await new Promise((resolve) => {
    const check = () => {
      const ok = [...document.querySelectorAll('.ProseMirror')].some((e) => e.checkVisibility({ opacityProperty: true }) && e.textContent.length > 200)
      if (ok) requestAnimationFrame(() => setTimeout(resolve, 0)); else requestAnimationFrame(check)
    }
    check()
  })
  return Math.round(performance.now() - start)
}, p)

// 1. Cold opens: distinct notes near each size (a note opened before is a warm tab).
for (const set of openSets) {
  const times = []
  let res = null
  for (const [i, t] of set.entries()) {
    await page.evaluate(() => window.__koreDev.openLink('kore://today')); await settled(page)
    await page.evaluate(() => window.__nav.reset())
    if (i === set.length - 1) res = await prof(async () => { times.push(await open(t.p)); await settled(page) })
    else { times.push(await open(t.p)); await settled(page) }
  }
  report(`cold open ~${set[0].n} chars [${FLAGS || 'base'}]`, res, { sizes: set.map((t) => t.n), times, gaps: await frameGaps() })
}

if (process.env.OPENS_ONLY) { await browser.close(); process.exit(0) }
// 2. Scroll each long note with the caret inside, like reading after writing.
for (const t of targets.slice(1)) {
  await open(t.p); await settled(page)
  await page.locator('.ProseMirror:visible p').first().click({ position: { x: 2, y: 6 } }).catch(() => {})
  await settled(page)
  await page.mouse.move(720, 450)
  await page.evaluate(() => window.__nav.reset())
  const res = await prof(async () => {
    for (let pass = 0; pass < 2; pass++) {
      for (let s = 0; s < 30; s++) { await page.mouse.wheel(0, pass ? -160 : 160); await page.waitForTimeout(30) }
    }
    await page.waitForTimeout(500)
  })
  report(`scroll ${t.n} chars`, res, { gaps: await frameGaps() })
}

// 3. Typing in each long note: key to the next painted frame.
for (const t of targets.slice(1)) {
  await open(t.p); await settled(page)
  await page.locator('.ProseMirror:visible p').first().click({ position: { x: 2, y: 6 } }).catch(() => {})
  await settled(page)
  await page.evaluate(() => {
    window.__keys = []
    if (window.__keysOn) return
    window.__keysOn = true
    window.addEventListener('keydown', (e) => {
      const ts = e.timeStamp
      requestAnimationFrame(() => setTimeout(() => window.__keys.push(performance.now() - ts), 0))
    }, true)
  })
  await page.evaluate(() => window.__nav.reset())
  const res = await prof(async () => {
    for (const k of 'the quick brown fox jumps ') { await page.keyboard.press(k === ' ' ? 'Space' : k); await page.waitForTimeout(80) }
    await page.waitForTimeout(1500)
  })
  const keys = await page.evaluate(() => window.__keys.map(Math.round).sort((a, b) => a - b))
  report(`typing ${t.n} chars`, res, { keyMedian: keys[Math.floor(keys.length / 2)], keyP95: keys[Math.floor(keys.length * 0.95)], keys, gaps: await frameGaps() })
}

await browser.close()

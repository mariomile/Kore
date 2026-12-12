// WebKit timeline + JS samples for the navigations Mario does all day.
import { profile, flatten } from './wkprof.mjs'
import { webkit, openVault, settled } from './lib.mjs'
const REDUCED = process.env.REDUCED === '1'
const ONLY = process.env.ONLY
const TOP = Number(process.env.TOP ?? 14)
const browser = await webkit.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: REDUCED ? 'reduce' : 'no-preference' })
const page = await context.newPage()
page.setDefaultTimeout(60000)
await openVault(page)
const btn = (name) => page.getByRole('button', { name, exact: true }).first()
const short = (f) => `${f.name || '(anon)'} ${(f.url || '').split('/').pop().split('?')[0]}:${f.line}`

function report(label, { records, samples }, t) {
  const flat = flatten(records)
  const tot = {}
  for (const r of flat) { const d = r.end - r.start; if (d <= 0) continue; tot[r.type] ??= { n: 0, ms: 0, max: 0 }; tot[r.type].n++; tot[r.type].ms += d; tot[r.type].max = Math.max(tot[r.type].max, d) }
  const self = new Map(), incl = new Map()
  for (const s of samples) {
    const fr = s.stackFrames
    if (!fr.length) continue
    const leaf = short(fr[0]); self.set(leaf, (self.get(leaf) ?? 0) + 1)
    const seen = new Set()
    for (const f of fr) { const k = short(f); if (seen.has(k)) continue; seen.add(k); incl.set(k, (incl.get(k) ?? 0) + 1) }
  }
  const top = (m) => [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, TOP).map(([k, v]) => `${String(v).padStart(5)}  ${k}`).join('\n')
  console.log(`\n################ ${label}   (reducedMotion=${REDUCED} noVT=${process.env.NOVT === '1'} base=${process.env.BASE ?? 'default'})`)
  console.log('page-side:', JSON.stringify(t))
  console.log('timeline totals (ms):', Object.entries(tot).sort((a, b) => b[1].ms - a[1].ms).map(([k, v]) => `${k} ${v.ms.toFixed(0)} (n=${v.n}, max ${v.max.toFixed(0)})`).join(' | '))
  console.log(`JS samples: ${samples.length} (~ms)`)
  console.log('-- self:\n' + top(self))
  console.log('-- inclusive:\n' + top(incl))
}

async function run(label, locatorOrFn) {
  if (ONLY && !label.includes(ONLY)) { if (typeof locatorOrFn !== 'function') await locatorOrFn.click(); else await locatorOrFn(true); await settled(page); return }
  let box
  if (typeof locatorOrFn !== 'function') {
    box = await locatorOrFn.boundingBox()
    await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2)
    await page.waitForTimeout(300)
  }
  await page.evaluate(() => window.__nav.reset())
  const res = await profile(async () => {
    if (typeof locatorOrFn === 'function') await locatorOrFn(false)
    else { await page.mouse.down(); await page.waitForTimeout(90); await page.mouse.up() }
    await settled(page)
  })
  const t = await page.evaluate(() => {
    const n = window.__nav
    const up = n.events.findLast((e) => e.type === 'click') ?? n.events.findLast((e) => e.type === 'keydown')
    const T0 = up?.ts ?? 0
    const v = n.vt[0]
    const muts = n.muts.filter((m) => m.t >= T0)
    const fr = n.frames.filter((f) => f >= T0 - 20)
    const gaps = []
    for (let i = 1; i < fr.length; i++) if (fr[i] - fr[i - 1] > 40) gaps.push(`${Math.round(fr[i] - fr[i - 1])}@${Math.round(fr[i - 1] - T0)}`)
    return { firstMut: muts.length ? Math.round(muts[0].t - T0) : null, lastMut: muts.length ? Math.round(muts.at(-1).t - T0) : null, gaps: gaps.join(' '), vt: v ? { call: Math.round(v.call - T0), cb: Math.round(v.cbStart - T0), hold: Math.round(v.cbEnd - T0), ready: Math.round((v.ready ?? 0) - T0), fin: Math.round((v.finished ?? 0) - T0) } : null }
  })
  report(label, res, t)
}

// warm up
await btn('All notes').click(); await settled(page); await btn('Tasks').click(); await settled(page); await btn('Daily notes').click(); await settled(page)
const notes = await page.evaluate(() => window.__koreDev.query("select path from notes where kind='note' and path like 'Knowledge/%' order by path limit 4", []).map((r) => r.path))
for (const p of notes) { await page.evaluate((path) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(path)}`), p); await settled(page) }
const tab = (i) => page.locator(`[role="tab"][data-tab-key="note:${notes[i]}"]`).first()
await tab(0).click(); await settled(page); await tab(1).click(); await settled(page)

await run('tab switch (warm note) #1', tab(0))
await run('tab switch (warm note) #2', tab(2))
await run('note tab -> All notes', btn('All notes'))
await run('All notes -> Tasks', btn('Tasks'))
await run('Tasks -> Daily notes', btn('Daily notes'))
await run('Daily -> All notes', btn('All notes'))
const row = page.locator('[data-note-path]').nth(8)
await run('list -> note (cold open, dblclick)', async () => { await row.dblclick() })
await browser.close()

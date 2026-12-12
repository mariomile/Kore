// Temporary probe: scrolls notes of several shapes with wheel events and reports, per frame, what the main thread did.
import { profile, flatten } from './wkprof.mjs'
import { chromium, webkit, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
const INTERVAL = Number(process.env.INTERVAL ?? 8)
const SECONDS = Number(process.env.SECONDS ?? 2.5)
const NOTES = (process.env.NOTES ?? 'short,long,work120,work30,prose120').split(',')
const SPEEDS = (process.env.SPEEDS ?? 'slow:8,medium:30,fast:120').split(',').map((s) => s.split(':')).map(([name, dy]) => ({ name, dy: Number(dy) }))
const PRE = process.env.PRE // page script run once the note is open (an experiment)
const PX = Number(process.env.PX ?? 0.5) // where the pointer rests across the scroller: 0.5 over the text, 0.97 beside it
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const pct = (xs, p) => { const s = [...xs].sort((a, b) => a - b); return s.length ? s[Math.min(s.length - 1, Math.floor(p * (s.length - 1)))] : null }
// The synthetic notes take the place of three indexed articles: a file the index has never seen does not open by link.
const HOSTS = [
  'Input/Readwise/Articles/Galhanlo Kelbrami Voice Fenzeti Chozeka 375.md',
  'Input/Readwise/Articles/Growth Rosfenlo Kelruka Growth Rupello 324.md',
  'Input/Readwise/Articles/Outcome Tortimi Marmicho Agent Lokalo 399.md',
]
const PATHS = {
  short: 'Input/Readwise/Articles/Velocity Chochomi Samika Norruka Martorti 250.md',
  long: 'Input/Readwise/Books/The Long Import.md',
  work120: HOSTS[0], work30: HOSTS[1], prose120: HOSTS[2],
}
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 } })
const page = await context.newPage()
page.setDefaultTimeout(180000)
await openVault(page)
await page.evaluate((notes) => { for (const n of notes) window.__koreDev.files.write(n.path, n.text) }, SYNTH.map((n, i) => ({ path: HOSTS[i], text: n.text })))
const quiet = () => page.waitForFunction(() => { const fr = window.__nav.frames; const now = performance.now(); if (fr.length < 100) return false; for (let i = fr.length - 1; i > 0 && now - fr[i] < 2000; i--) if (fr[i] - fr[i - 1] > 40) return false; return true }, undefined, { timeout: 180000, polling: 500 })

async function wheelRun(dy, seconds) {
  const steps = Math.round((seconds * 1000) / INTERVAL)
  const trips = []
  for (let i = 0; i < steps; i++) { const a = performance.now(); await page.mouse.wheel(0, dy); trips.push(performance.now() - a); const w = INTERVAL - (performance.now() - a); if (w > 0) await sleep(w) }
  return trips
}

for (const name of NOTES) {
  const path = PATHS[name]
  await page.evaluate((p) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`), path)
  // The note is open once its tab is the selected one and its own editor (not the page left behind) has drawn its blocks.
  await page.waitForFunction((p) => {
    const tab = document.querySelector(`[role="tab"][data-tab-key="note:${CSS.escape(p)}"]`) ?? [...document.querySelectorAll('[role="tab"]')].find((t) => t.getAttribute('data-tab-key') === `note:${p}`)
    const pm = document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface')
    return tab?.getAttribute('aria-selected') === 'true' && pm !== null && pm.children.length > 3
  }, path, { timeout: 120000, polling: 100 })
  await settled(page, 1500)
  await quiet()
  const info = await page.evaluate((px) => {
    const pm = document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface')
    let sc = pm
    while (sc && !(sc.scrollHeight > sc.clientHeight + 4 && /auto|scroll/.test(getComputedStyle(sc).overflowY))) sc = sc.parentElement
    if (!sc) return { missing: true, editors: document.querySelectorAll('.ProseMirror').length, loading: document.querySelectorAll('.kore-note-loading').length, text: document.querySelector('[data-page-surface]')?.textContent?.slice(0, 200) }
    window.__sc = sc
    window.__scrolls = []
    window.__wheels = []
    if (!sc.__probed) {
      sc.__probed = true
      sc.addEventListener('scroll', () => window.__scrolls.push({ t: performance.now(), top: sc.scrollTop }), { passive: true })
      // At the moment a wheel event reaches script: how far has the scroller already moved?
      sc.addEventListener('wheel', (e) => window.__wheels.push({ t: performance.now(), ts: e.timeStamp, dy: e.deltaY, top: sc.scrollTop, cancelable: e.cancelable }), { passive: true })
    }
    const r = sc.getBoundingClientRect()
    return { x: r.left + r.width * px, y: r.top + r.height / 2, scrollHeight: sc.scrollHeight, clientHeight: sc.clientHeight, pmNodes: pm.querySelectorAll('*').length, blocks: pm.children.length, chars: pm.textContent.length }
  }, PX)
  console.log(`\n### ${ENGINE} ${name}: ${JSON.stringify(info)}`)
  if (info.missing) continue
  await page.mouse.move(info.x, info.y)
  if (PRE) await page.evaluate(PRE)
  for (const { name: speed, dy } of SPEEDS) {
    for (const dir of [1, -1]) {
      await page.evaluate(() => { window.__nav.reset(); window.__scrolls.length = 0; window.__wheels.length = 0 })
      const run = () => wheelRun(dy * dir, SECONDS)
      let trips, prof = null
      if (ENGINE === 'webkit' && dir === 1 && process.env.TIMELINE !== '0') { prof = await profile(run, { settle: () => sleep(250) }); trips = prof.result } else { trips = await run(); await sleep(250) }
      const data = await page.evaluate(() => ({ frames: window.__nav.frames.slice(), scrolls: window.__scrolls.slice(), wheels: window.__wheels.slice() }))
      const first = data.scrolls[0]?.t, last = data.scrolls.at(-1)?.t
      const fr = first === undefined ? [] : data.frames.filter((f) => f >= first - 20 && f <= last + 20)
      const gaps = []; for (let i = 1; i < fr.length; i++) gaps.push(fr[i] - fr[i - 1])
      const sgaps = []; for (let i = 1; i < data.scrolls.length; i++) sgaps.push(data.scrolls[i].t - data.scrolls[i - 1].t)
      // lead: scrollTop at wheel dispatch minus the deltas script had seen before this event (0 = scrolling waits for script)
      let seen = 0; const startTop = data.wheels[0]?.top ?? 0; const leads = []
      for (const w of data.wheels) { leads.push(Math.abs(w.top - startTop) - Math.abs(seen)); seen += w.dy }
      const line = {
        speed, dir: dir === 1 ? 'down' : 'up', pxPerS: Math.round((dy * 1000) / INTERVAL), frames: fr.length,
        fps: fr.length > 1 ? Math.round((fr.length - 1) / ((fr.at(-1) - fr[0]) / 1000)) : null,
        gapP50: gaps.length ? +pct(gaps, 0.5).toFixed(1) : null, gapP95: gaps.length ? +pct(gaps, 0.95).toFixed(1) : null, gapMax: gaps.length ? +Math.max(...gaps).toFixed(1) : null,
        over12: gaps.filter((g) => g > 12).length, over20: gaps.filter((g) => g > 20).length, over34: gaps.filter((g) => g > 34).length, over50: gaps.filter((g) => g > 50).length,
        scrollEvents: data.scrolls.length, scrollGapP50: sgaps.length ? +pct(sgaps, 0.5).toFixed(1) : null, scrollGapP95: sgaps.length ? +pct(sgaps, 0.95).toFixed(1) : null,
        wheelEvents: data.wheels.length, wheelCancelable: data.wheels.filter((w) => w.cancelable).length, leadP50: leads.length ? Math.round(pct(leads, 0.5)) : null, leadMax: leads.length ? Math.round(Math.max(...leads)) : null,
        tripP50: +pct(trips, 0.5).toFixed(1), tripP95: +pct(trips, 0.95).toFixed(1),
      }
      console.log(JSON.stringify(line))
      if (prof) {
        const flat = flatten(prof.records)
        const byType = new Map()
        for (const r of flat) { const e = byType.get(r.type) ?? { n: 0, ms: 0, max: 0 }; const d = r.end - r.start; e.n++; e.ms += d; e.max = Math.max(e.max, d); byType.set(r.type, e) }
        const f = Math.max(1, fr.length)
        const parts = [...byType.entries()].filter(([, e]) => e.ms >= 1).sort((a, b) => b[1].ms - a[1].ms).map(([t, e]) => `${t} n=${e.n} ${e.ms.toFixed(0)}ms (${(e.ms / f).toFixed(2)}/frame, max ${e.max.toFixed(1)})`)
        console.log(`   timeline: ${parts.join(' | ')}`)
        const paints = flat.filter((r) => r.type === 'Paint')
        const shapes = new Map()
        if (paints[0] && !globalThis.__shown) { globalThis.__shown = true; console.log(`   paint record data: ${JSON.stringify(paints[0].data)}`) }
        for (const p of paints) { const d = p.data ?? {}; const q = d.clip ?? d.quad; const w = q ? Math.round(Math.abs(q[2] - q[0])) : Math.round(d.width ?? -1); const h = q ? Math.round(Math.abs(q[5] - q[1])) : Math.round(d.height ?? -1); const k = `${w}x${h}`; const e = shapes.get(k) ?? { n: 0, ms: 0 }; e.n++; e.ms += p.end - p.start; shapes.set(k, e) }
        console.log(`   paint rects: ${[...shapes.entries()].sort((a, b) => b[1].ms - a[1].ms).slice(0, 8).map(([k, e]) => `${k} n=${e.n} ${e.ms.toFixed(0)}ms`).join(' | ')}`)
        const self = new Map()
        for (const st of prof.samples) { const top = st.stackFrames?.[0]; if (!top) continue; const key = `${top.name || '(anon)'}`; self.set(key, (self.get(key) ?? 0) + 1) }
        console.log(`   js samples ${prof.samples.length}: ${[...self.entries()].sort((a, b) => b[1] - a[1]).slice(0, 8).map(([k, v]) => `${k} ${v}`).join(', ')}`)
      }
    }
  }
}
await browser.close()

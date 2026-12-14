import { createRequire } from 'node:module'
const require = createRequire(import.meta.url)
export const { chromium, webkit } = require(process.env.PROBE_PLAYWRIGHT ?? 'playwright')
export const BASE = process.env.BASE ?? 'http://127.0.0.1:5198/'

/** Runs in the page before the app: clock shift + navigation probes. */
export function installProbes() {
  const shift = new Date('2026-10-09T10:00:00').getTime() - Date.now()
  const RealDate = Date
  class SeedDate extends RealDate {
    constructor(...args) { if (args.length === 0) super(RealDate.now() + shift); else super(...args) }
    static now() { return super.now() + shift }
  }
  window.Date = SeedDate
  const nav = { events: [], vt: [], polls: [], lt: [], frames: [], muts: [] }
  window.__nav = nav
  for (const type of ['pointerdown', 'pointerup', 'click', 'keydown']) {
    window.addEventListener(type, (e) => nav.events.push({ type, ts: e.timeStamp, now: performance.now() }), true)
  }
  try {
    new PerformanceObserver((l) => { for (const e of l.getEntries()) nav.lt.push({ s: e.startTime, d: e.duration }) }).observe({ type: 'longtask', buffered: true })
  } catch {}
  const install = () => {
    const orig = document.startViewTransition?.bind(document)
    if (orig) {
      document.startViewTransition = (cb) => {
        const rec = { call: performance.now() }
        nav.vt.push(rec)
        const t = orig(async () => {
          rec.cbStart = performance.now()
          try { await cb() } finally { rec.cbEnd = performance.now() }
        })
        t.ready.then(() => { rec.ready = performance.now() }, () => { rec.readyRejected = performance.now() })
        t.finished.then(() => { rec.finished = performance.now() }, () => { rec.finishedRejected = performance.now() })
        return t
      }
    }
    const qsa = document.querySelectorAll.bind(document)
    document.querySelectorAll = (sel) => {
      if (sel === '.kore-note-loading') nav.polls.push(performance.now())
      return qsa(sel)
    }
  }
  install()
  const tick = (now) => { nav.frames.push(now); requestAnimationFrame(tick) }
  requestAnimationFrame(tick)
  const startMut = () => {
    if (!document.body) { setTimeout(startMut, 5); return }
    new MutationObserver((records) => { nav.muts.push({ t: performance.now(), n: records.length }) }).observe(document.body, { childList: true, subtree: true })
  }
  startMut()
  nav.reset = () => { nav.events.length = 0; nav.vt.length = 0; nav.polls.length = 0; nav.lt.length = 0; nav.frames.length = 0; nav.muts.length = 0 }
  nav.loading = () => {
    for (const el of document.querySelectorAll('.kore-note-loading, [role=status][aria-label="Opening note"]')) {
      if (el.checkVisibility && !el.checkVisibility()) continue
      const r = el.getBoundingClientRect()
      if (r.bottom > 0 && r.top < innerHeight && r.width > 0) return true
    }
    return false
  }
}

export async function openVault(page, { seed = 'obsidian', noVT = process.env.NOVT === '1' } = {}) {
  // NOVT=1: the app sees no View Transition API, so pages swap in place (no hold, no fade) without touching reduced-motion CSS
  if (noVT) await page.addInitScript(() => { try { delete Document.prototype.startViewTransition } catch {} ; Object.defineProperty(document, 'startViewTransition', { value: undefined, configurable: true }) })
  await page.addInitScript(installProbes)
  page.on('pageerror', (e) => console.error('pageerror', String(e).slice(0, 300)))
  await page.goto(`${BASE}?seed=${seed}`)
  await page.waitForFunction(() => {
    const dev = window.__koreDev
    if (dev === undefined) return false
    const indexed = dev.query('select count(*) as count from notes', [])[0].count
    const fr = window.__nav.frames
    // quiet: no frame gap > 60ms in the last 3 s (works without longtask API too)
    const now = performance.now()
    let quiet = fr.length > 100
    for (let i = fr.length - 1; i > 0 && now - fr[i] < 3000; i--) if (fr[i] - fr[i - 1] > 60) { quiet = false; break }
    return indexed >= dev.files.list().length && quiet
  }, undefined, { timeout: 300000, polling: 1000 })
}

/** Wait until nothing is loading, no VT is running and the DOM has been quiet for `quietMs`. */
export async function settled(page, quietMs = 400) {
  await page.waitForFunction((quietMs) => {
    const nav = window.__nav
    const now = performance.now()
    const vt = nav.vt.at(-1)
    if (vt && vt.finished === undefined && vt.finishedRejected === undefined) return false
    if (nav.loading()) return false
    const lastMut = nav.muts.at(-1)?.t ?? 0
    const lastEvent = nav.events.at(-1)?.now ?? 0
    return now - Math.max(lastMut, lastEvent) > quietMs
  }, quietMs, { timeout: 30000, polling: 50 })
}

export function summarize(data) {
  const click = data.events.findLast((e) => e.type === 'click') ?? data.events.findLast((e) => e.type === 'keydown')
  const down = data.events.find((e) => e.type === 'pointerdown')
  if (!click) return null
  const T0 = click.ts
  const vt = data.vt.find((v) => v.call >= T0 - 1)
  const muts = data.muts.filter((m) => m.t >= T0)
  const polls = data.polls.filter((p) => p >= T0)
  const frames = data.frames.filter((f) => f >= T0 - 50)
  let maxGap = 0, gapAt = 0
  for (let i = 1; i < frames.length; i++) { const g = frames[i] - frames[i - 1]; if (g > maxGap) { maxGap = g; gapAt = frames[i - 1] - T0 } }
  const lt = data.lt.filter((l) => l.s + l.d >= T0).map((l) => ({ at: Math.round(l.s - T0), d: Math.round(l.d) }))
  const out = {
    handlerDelay: Math.round(click.now - click.ts),
    firstMut: muts.length ? Math.round(muts[0].t - T0) : null,
    lastMut: muts.length ? Math.round(muts.at(-1).t - T0) : null,
    maxFrameGap: Math.round(maxGap), gapAt: Math.round(gapAt),
    longTasks: lt,
    blocked: lt.reduce((a, l) => a + l.d, 0),
  }
  if (vt) {
    out.vt = {
      call: Math.round(vt.call - T0),
      oldCaptured: Math.round(vt.cbStart - T0),
      commitDone: polls.length ? Math.round(polls[0] - T0) : null,
      holdEnd: Math.round(vt.cbEnd - T0),
      polls: polls.length,
      ready: vt.ready !== undefined ? Math.round(vt.ready - T0) : null,
      finished: vt.finished !== undefined ? Math.round(vt.finished - T0) : null,
    }
    // new page starts to show 30% into the 150ms page-in animation, fully shown at its end
    out.firstVisible = out.vt.ready === null ? null : out.vt.ready + 45
    out.fullyVisible = out.vt.finished
  } else {
    out.firstVisible = out.firstMut
    out.fullyVisible = out.lastMut
  }
  return out
}

export async function measure(page, label, action, { quietMs = 400 } = {}) {
  await page.evaluate(() => window.__nav.reset())
  await action()
  await settled(page, quietMs)
  const data = await page.evaluate(() => {
    const n = window.__nav
    return { events: n.events.slice(), vt: n.vt.map((v) => ({ ...v })), polls: n.polls.slice(), lt: n.lt.slice(), frames: n.frames.slice(), muts: n.muts.slice() }
  })
  return { label, ...summarize(data) }
}

export const median = (xs) => { const s = xs.filter((x) => x !== null && x !== undefined).sort((a, b) => a - b); return s.length ? s[Math.floor((s.length - 1) / 2)] : null }

// Temporary probe (WebKit): scrolls a note or the daily stream with the wheel and prints what the main thread
// did, on average per frame and inside every stall, with the script stacks that were running.
import { pageSession } from './wkprof.mjs'
import { webkit, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'

const TARGETS = (process.env.TARGETS ?? 'long,work120,prose120').split(',')
const CARET = process.env.CARET === '1' // click into the text first, the way a note is read after writing in it
const DY = Number(process.env.DY ?? 60)
const STEPS = Number(process.env.STEPS ?? 250)
const INTERVAL = Number(process.env.INTERVAL ?? 8)
const THRESH = Number(process.env.THRESH ?? 30)
const PX = Number(process.env.PX ?? 0.5)
const PRE = process.env.PRE
const STACK = Number(process.env.STACK ?? 7)
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const pct = (xs, p) => {
  const s = [...xs].sort((a, b) => a - b)
  return s.length ? s[Math.min(s.length - 1, Math.floor(p * (s.length - 1)))] : 0
}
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
const file = (url) =>
  String(url ?? '')
    .split('/')
    .pop()
    .split('?')[0]
const frameName = (f) => `${f.name || '(anon)'}${f.url ? `@${file(f.url)}:${f.line}` : ''}`

const browser = await webkit.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 } })
const page = await context.newPage()
page.setDefaultTimeout(180000)
await openVault(page)
if (TARGETS.some((t) => t.startsWith('work') || t.startsWith('prose'))) {
  await page.evaluate(
    (notes) => {
      for (const n of notes) window.__koreDev.files.write(n.path, n.text)
    },
    SYNTH.map((n, i) => ({ path: HOSTS[i], text: n.text })),
  )
  await sleep(3000)
}
const quiet = () =>
  page.waitForFunction(
    () => {
      const fr = window.__nav.frames
      const now = performance.now()
      if (fr.length < 100) return false
      for (let i = fr.length - 1; i > 0 && now - fr[i] < 2000; i--)
        if (fr[i] - fr[i - 1] > 40) return false
      return true
    },
    undefined,
    { timeout: 180000, polling: 500 },
  )

async function openTarget(name) {
  if (name === 'daily') {
    // The continuous daily stream: every day is its own editor, mounted as it scrolls into view.
    await page.getByRole('button', { name: 'Search', exact: true }).click()
    const palette = page.getByRole('dialog', { name: 'Command palette' })
    await palette.getByPlaceholder('Search notes, or > for commands…').fill('>Open settings')
    await palette.getByText('Open settings', { exact: true }).click()
    await page.getByRole('button', { name: 'Writing', exact: true }).click()
    await page.getByRole('radio', { name: /Continuous/ }).check()
    await page.getByRole('button', { name: 'Close settings' }).click()
    await page.evaluate(() => window.__koreDev.openLink('kore://today'))
    await sleep(3000)
    return
  }
  if (name === 'today') {
    await page.evaluate(() => window.__koreDev.openLink('kore://today'))
    await sleep(3000)
    return
  }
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
}

const total = { frames: 0, over20: 0, over34: 0, over50: 0, stalls: 0, busyStalls: 0, worst: 0 }
for (const name of TARGETS) {
  await openTarget(name)
  await settled(page, 1500)
  await quiet()
  const info = await page.evaluate((px) => {
    const surface = document.querySelector('[data-page-surface]') ?? document.body
    const box = surface.getBoundingClientRect()
    let sc = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
    while (
      sc &&
      !(sc.scrollHeight > sc.clientHeight + 4 && /auto|scroll/.test(getComputedStyle(sc).overflowY))
    )
      sc = sc.parentElement
    if (!sc) return { missing: true }
    window.__sc = sc
    // A passive listener of ours changes nothing; it only reads whether WebKit lets script cancel the wheel (= scrolling waits for script).
    if (!window.__wheelProbe) {
      window.__wheelProbe = { n: 0, cancelable: 0 }
      window.addEventListener(
        'wheel',
        (e) => {
          window.__wheelProbe.n++
          if (e.cancelable) window.__wheelProbe.cancelable++
        },
        { capture: true, passive: true },
      )
    }
    const r = sc.getBoundingClientRect()
    const x = r.left + r.width * px,
      y = r.top + r.height / 2
    const text = [...sc.querySelectorAll('.ProseMirror p')].find((p) => {
      const b = p.getBoundingClientRect()
      return (
        b.top > r.top + 80 && b.bottom < r.bottom - 80 && b.width > 40 && p.textContent.length > 20
      )
    })
    const tb = text?.getBoundingClientRect()
    return {
      x,
      y,
      caretAt: tb ? { x: tb.left + 2, y: tb.top + 8 } : null,
      scrollHeight: sc.scrollHeight,
      clientHeight: sc.clientHeight,
      editors: sc.querySelectorAll('.ProseMirror').length,
      nodes: sc.querySelectorAll('*').length,
      cls: String(sc.className).slice(0, 80),
    }
  }, PX)
  console.log(`\n\n######## ${name}${CARET ? ' (caret in the note)' : ''}: ${JSON.stringify(info)}`)
  if (info.missing) continue
  if (CARET && info.caretAt) {
    await page.mouse.click(info.caretAt.x, info.caretAt.y)
    await sleep(600)
  }
  await page.mouse.move(info.x, info.y)
  await sleep(300)
  if (PRE) await page.evaluate(PRE)

  const session = pageSession()
  const records = []
  let samples = null
  const onRecord = (e) => records.push(e.record)
  const done = new Promise((resolve) =>
    session.once('ScriptProfiler.trackingComplete', (e) => {
      samples = e.samples?.stackTraces ?? []
      resolve()
    }),
  )
  session.on('Timeline.eventRecorded', onRecord)
  await session.send('Timeline.enable').catch(() => {})
  await session.send('Timeline.start', { maxCallStackDepth: 16 })
  await session.send('ScriptProfiler.startTracking', { includeSamples: true })
  await page.evaluate(() => {
    window.__nav.reset()
    window.__wheelProbe.n = 0
    window.__wheelProbe.cancelable = 0
    window.__syncAt = performance.now()
    console.timeStamp('probe-sync')
  })
  const marks = []
  for (const dir of [1, -1]) {
    marks.push(await page.evaluate(() => performance.now()))
    for (let i = 0; i < STEPS; i++) {
      const a = performance.now()
      await page.mouse.wheel(0, DY * dir)
      const w = INTERVAL - (performance.now() - a)
      if (w > 0) await sleep(w)
    }
    marks.push(await page.evaluate(() => performance.now()))
    await sleep(500)
  }
  const pageData = await page.evaluate(() => ({
    frames: window.__nav.frames.slice(),
    syncAt: window.__syncAt,
    top: window.__sc.scrollTop,
    wheels: window.__wheelProbe,
  }))
  console.log(
    `\n== ${name}: wheel events seen by script ${pageData.wheels.n}, cancelable (scrolling had to wait for script) ${pageData.wheels.cancelable}`,
  )
  await session.send('Timeline.stop')
  await session.send('ScriptProfiler.stopTracking')
  await Promise.race([done, sleep(8000)])
  session.off('Timeline.eventRecorded', onRecord)

  // Flatten, keeping parents; roots are the main thread's tasks.
  const flat = []
  const walk = (rs, parent) => {
    for (const r of rs) {
      const item = {
        type: r.type,
        start: r.startTime * 1000,
        end: (r.endTime ?? r.startTime) * 1000,
        data: r.data ?? {},
        stack: r.stackTrace,
        parent,
        children: [],
      }
      if (parent) parent.children.push(item)
      flat.push(item)
      if (r.children) walk(r.children, item)
    }
  }
  walk(records, null)
  const sync = flat.find((r) => r.type === 'TimeStamp' && r.data.message === 'probe-sync')
  if (!sync) {
    console.log('no sync record; types seen:', [...new Set(flat.map((r) => r.type))].join(','))
    continue
  }
  const offset = sync.start - pageData.syncAt // timeline ms = page ms + offset
  const roots = flat
    .filter((r) => r.parent === null && r.end > r.start)
    .sort((a, b) => a.start - b.start)
  const dur = (r) => r.end - r.start
  const label = (r) =>
    r.type === 'EventDispatch'
      ? `event:${r.data.type}`
      : r.type === 'TimerFire'
        ? 'timer'
        : r.type === 'FunctionCall'
          ? `call:${file(r.data.scriptName)}:${r.data.scriptLine}`
          : r.type
  const installs = new Map()
  for (const r of flat) if (r.type === 'TimerInstall') installs.set(r.data.timerId, r)
  const stackOf = (st) =>
    (st?.callFrames ?? st ?? [])
      .slice(0, STACK)
      .map((f) => `${f.functionName || '(anon)'}@${file(f.url)}:${f.lineNumber}`)
      .join(' < ')
  const sampleTimes = (samples ?? []).map((s) => s.timestamp * 1000)
  const samplesIn = (a, b) =>
    (samples ?? []).filter((s, i) => sampleTimes[i] >= a && sampleTimes[i] <= b)
  const topStacks = (list, depth = STACK, n = 4) => {
    const m = new Map()
    for (const s of list) {
      const key = (s.stackFrames ?? []).slice(0, depth).map(frameName).join(' < ')
      m.set(key, (m.get(key) ?? 0) + 1)
    }
    return [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, n)
  }
  if (process.env.DEBUG_CLOCK) {
    const h = new Map()
    for (const t of sampleTimes) {
      const k = Math.floor(t / 250) * 250
      h.set(k, (h.get(k) ?? 0) + 1)
    }
    console.log(
      `   sample histogram (250 ms buckets): ${[...h.entries()]
        .sort((a, b) => a[0] - b[0])
        .map(([k, v]) => `${k}:${v}`)
        .join(' ')}`,
    )
  }
  if (process.env.DEBUG_CLOCK)
    console.log(
      `   clocks: records ${Math.min(...flat.map((r) => r.start)).toFixed(0)}..${Math.max(...flat.map((r) => r.end)).toFixed(0)} ms, samples ${samples?.length} ${Math.min(...sampleTimes).toFixed(0)}..${Math.max(...sampleTimes).toFixed(0)} ms, sync ${sync.start.toFixed(0)}, marks ${marks.map((m) => (m + offset).toFixed(0)).join(',')}`,
    )
  if (samples?.length && !globalThis.__sampleShown) {
    globalThis.__sampleShown = true
    console.log(`   (sample shape: ${JSON.stringify(samples[0]).slice(0, 300)})`)
  }

  {
    const all = samples ?? []
    const self = new Map()
    for (const st of all) {
      const k = frameName(st.stackFrames?.[0] ?? {})
      self.set(k, (self.get(k) ?? 0) + 1)
    }
    console.log(
      `\n== ${name}: script samples over the whole recording: ${all.length} (about 1 ms each). Self: ${[
        ...self.entries(),
      ]
        .sort((x, y) => y[1] - x[1])
        .slice(0, 12)
        .map(([k, v]) => `${k} ${v}`)
        .join(', ')}`,
    )
    for (const [k, v] of topStacks(all, STACK + 3, 10))
      console.log(`      ${String(v).padStart(4)}  ${k}`)
  }
  for (const [index, dirName] of [
    [0, 'down'],
    [1, 'up'],
  ]) {
    const from = marks[index * 2] + offset,
      to = marks[index * 2 + 1] + offset
    const frames = pageData.frames.map((f) => f + offset).filter((f) => f >= from && f <= to)
    const gaps = []
    for (let i = 1; i < frames.length; i++) gaps.push(frames[i] - frames[i - 1])
    const inPass = roots.filter((r) => r.end > from && r.start < to)
    // main-thread time spent inside each frame interval
    // merged, so a record reported twice (WebKit lists some paints under two names) counts once
    const merged = []
    for (const r of inPass) {
      const last = merged.at(-1)
      if (last && r.start <= last.end) last.end = Math.max(last.end, r.end)
      else merged.push({ start: r.start, end: r.end })
    }
    const busy = []
    let cursor = 0
    for (let i = 1; i < frames.length; i++) {
      let sum = 0
      while (cursor < merged.length && merged[cursor].end <= frames[i - 1]) cursor++
      for (let j = cursor; j < merged.length && merged[j].start < frames[i]; j++)
        sum += Math.max(
          0,
          Math.min(merged[j].end, frames[i]) - Math.max(merged[j].start, frames[i - 1]),
        )
      busy.push(sum)
    }
    console.log(
      `\n== ${name} ${dirName}: ${frames.length} frames in ${((to - from) / 1000).toFixed(1)} s (${Math.round((frames.length - 1) / ((frames.at(-1) - frames[0]) / 1000))} fps) | frame gap p50 ${pct(gaps, 0.5).toFixed(1)} p95 ${pct(gaps, 0.95).toFixed(1)} max ${Math.max(0, ...gaps).toFixed(1)} | over 20 ms: ${gaps.filter((g) => g > 20).length}, over 34: ${gaps.filter((g) => g > 34).length}, over 50: ${gaps.filter((g) => g > 50).length} | main thread busy per frame p50 ${pct(busy, 0.5).toFixed(1)} p75 ${pct(busy, 0.75).toFixed(1)} p95 ${pct(busy, 0.95).toFixed(1)} max ${Math.max(0, ...busy).toFixed(1)} | frames over 8.3 ms busy: ${busy.filter((b) => b > 8.3).length}, over 16.7: ${busy.filter((b) => b > 16.7).length}`,
    )
    const byLabel = new Map()
    for (const r of inPass) {
      const k = label(r).replace(/^call:.*/, 'call')
      const e = byLabel.get(k) ?? { n: 0, ms: 0, max: 0 }
      e.n++
      e.ms += dur(r)
      e.max = Math.max(e.max, dur(r))
      byLabel.set(k, e)
    }
    console.log(
      `   tasks: ${[...byLabel.entries()]
        .sort((a, b) => b[1].ms - a[1].ms)
        .slice(0, 16)
        .map(([k, e]) => `${k} n=${e.n} ${e.ms.toFixed(0)}ms max ${e.max.toFixed(1)}`)
        .join(' | ')}`,
    )
    const nested = new Map()
    for (const r of flat) {
      if (r.end <= from || r.start >= to || r.parent === null) continue
      if (!['RecalculateStyles', 'Layout', 'Paint', 'Composite'].includes(r.type)) continue
      let top = r.parent
      while (top.parent) top = top.parent
      const k = `${r.type} inside ${label(top).replace(/^call:.*/, 'call')}`
      const e = nested.get(k) ?? { n: 0, ms: 0, max: 0 }
      e.n++
      e.ms += dur(r)
      e.max = Math.max(e.max, dur(r))
      nested.set(k, e)
    }
    console.log(
      `   forced inside script: ${
        [...nested.entries()]
          .sort((a, b) => b[1].ms - a[1].ms)
          .slice(0, 8)
          .map(([k, e]) => `${k} n=${e.n} ${e.ms.toFixed(0)}ms max ${e.max.toFixed(1)}`)
          .join(' | ') || 'none'
      }`,
    )

    // every stall: the frame intervals that ran long
    const stalls = []
    for (let i = 1; i < frames.length; i++) if (frames[i] - frames[i - 1] >= THRESH) stalls.push(i)
    stalls.sort((x, y) => frames[y] - frames[y - 1] - (frames[x] - frames[x - 1]))
    total.frames += frames.length
    total.over20 += gaps.filter((g) => g > 20).length
    total.over34 += gaps.filter((g) => g > 34).length
    total.over50 += gaps.filter((g) => g > 50).length
    total.stalls += stalls.length
    // A stall the main thread was busy through for 20 ms or more is the app's; the rest is the machine's.
    total.busyStalls += stalls.filter((i) => busy[i - 1] >= 20).length
    total.worst = Math.max(total.worst, ...gaps)
    console.log(
      `   stalls of ${THRESH} ms or more: ${stalls.length}${
        stalls.length
          ? ` (${stalls
              .map((i) => (frames[i] - frames[i - 1]).toFixed(0))
              .slice(0, 20)
              .join(', ')} ms)`
          : ''
      }`,
    )
    for (const i of stalls.slice(0, Number(process.env.SHOW ?? 5))) {
      const gap = frames[i] - frames[i - 1]
      const a = frames[i - 1],
        b = frames[i]
      const tasks = roots.filter((r) => r.end > a && r.start < b && dur(r) >= 1.5)
      console.log(`\n   STALL ${gap.toFixed(0)} ms at +${((a - from) / 1000).toFixed(2)} s:`)
      for (const r of tasks.slice(0, 8)) {
        const kids = new Map()
        const collect = (x) => {
          for (const c of x.children) {
            if (['RecalculateStyles', 'Layout', 'Paint', 'Composite'].includes(c.type)) {
              const e = kids.get(c.type) ?? { n: 0, ms: 0 }
              e.n++
              e.ms += dur(c)
              kids.set(c.type, e)
            }
            collect(c)
          }
        }
        collect(r)
        let extra = ''
        if (r.type === 'TimerFire') {
          const inst = installs.get(r.data.timerId)
          extra = inst
            ? ` installed (delay ${inst.data.timeout} ms${inst.data.singleShot === false ? ', repeating' : ''}) by: ${stackOf(inst.stack) || '(no stack)'}`
            : ' (installed before the recording)'
        }
        console.log(
          `     ${label(r)} ${dur(r).toFixed(1)} ms${[...kids.entries()].map(([t, e]) => ` [${t} n=${e.n} ${e.ms.toFixed(1)}ms]`).join('')}${extra}`,
        )
        const calls = []
        const collectCalls = (x) => {
          for (const c of x.children) {
            if (c.type === 'FunctionCall' && dur(c) >= 1) calls.push(c)
            collectCalls(c)
          }
        }
        collectCalls(r)
        for (const c of calls.sort((x, y) => dur(y) - dur(x)).slice(0, 4))
          console.log(
            `        function ${file(c.data.scriptName)}:${c.data.scriptLine} ${dur(c).toFixed(1)} ms`,
          )
        const inside = samplesIn(r.start, r.end)
        for (const [k, v] of topStacks(inside, STACK + 3, 3))
          console.log(`        ${String(v).padStart(4)}  ${k}`)
        for (const c of flat
          .filter((x) => x.type === 'Layout' && x.start >= r.start && x.end <= r.end && dur(x) >= 5)
          .slice(0, 2))
          console.log(
            `        layout ${dur(c).toFixed(1)} ms forced by: ${stackOf(c.stack) || '(not from script)'}`,
          )
      }
      if (tasks.length === 0)
        console.log(
          '     (no task over 1.5 ms: the time went outside the instrumented main-thread work)',
        )
    }
  }
}
console.log(
  `\n=== TOTAL ${process.env.LABEL ?? ''} ${TARGETS.join(',')}${CARET ? ' (caret in the note)' : ''}: ${total.frames} frames | gaps over 20 ms: ${total.over20}, over 34: ${total.over34}, over 50: ${total.over50}, worst ${total.worst.toFixed(0)} ms | stalls of ${THRESH} ms or more: ${total.stalls}, of which the main thread was busy for 20 ms or more: ${total.busyStalls}`,
)
await browser.close()

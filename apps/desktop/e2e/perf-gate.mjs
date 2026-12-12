// The performance gate: Chromium drives the production bundle (built with
// `vite build --mode bench`, which keeps the in-browser dev bridge) over the
// `?seed=obsidian` vault at a throttled CPU, times what a user feels, and
// fails when a median goes over its budget in e2e/perf-budgets.json.
//
// Run with `pnpm perf` from apps/desktop. `--skip-build` reuses the last bench bundle.
// Chromium comes from Playwright's download, or KORE_E2E_CHROMIUM.
//
// Stability: every metric is the median of several samples; a failing
// attempt is measured once more on a fresh page, and a metric fails only
// when it is over budget both times. Budgets carry margin over what CI
// measures on master and only ever go down.
import { spawn, spawnSync } from 'node:child_process'
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { chromium } from 'playwright'

const PORT = process.env['PERF_PORT'] ?? '5198'
const BASE = `http://127.0.0.1:${PORT}/`
// Under node_modules/.cache so typecheck, lint and git all ignore it.
const BUNDLE_DIR = 'node_modules/.cache/perf-gate'
const APP_DIR = fileURLToPath(new URL('..', import.meta.url))
const OUT_DIR = fileURLToPath(new URL('./shots/', import.meta.url))
const BUDGETS = JSON.parse(readFileSync(new URL('./perf-budgets.json', import.meta.url), 'utf8'))
// The seeded dailies end on this day; the page's clock starts there so the
// daily stream opens on a dense run of days, not weeks of empty ones.
const SEED_TODAY = '2026-10-09T10:00:00'
const SAMPLES = 5
const TYPED = 'the quick brown fox '

// ---- build + server --------------------------------------------------------
if (!process.argv.includes('--skip-build')) {
  const build = spawnSync(
    'pnpm',
    ['exec', 'vite', 'build', '--mode', 'bench', '--outDir', BUNDLE_DIR],
    {
      cwd: APP_DIR,
      stdio: 'inherit',
    },
  )
  if (build.status !== 0) {
    process.exit(build.status ?? 1)
  }
}
const server = spawn(
  'pnpm',
  [
    'exec',
    'vite',
    'preview',
    '--outDir',
    BUNDLE_DIR,
    '--port',
    PORT,
    '--strictPort',
    '--host',
    '127.0.0.1',
  ],
  { cwd: APP_DIR, stdio: 'ignore', detached: true },
)
function stopServer() {
  if (server.pid !== undefined) {
    try {
      process.kill(-server.pid, 'SIGTERM')
    } catch {
      // already gone
    }
  }
}
async function waitForServer() {
  for (let attempt = 0; attempt < 120; attempt += 1) {
    try {
      if ((await fetch(BASE)).ok) return
    } catch {
      // not up yet
    }
    await new Promise((resolve) => setTimeout(resolve, 500))
  }
  throw new Error(`preview server did not come up on ${BASE}`)
}

// ---- in-page probes --------------------------------------------------------
// Installed before the app loads: a shifted clock, plus the observers every
// scenario reads (Event Timing for input latency, Long Tasks for blocking).
function installProbes(seedToday) {
  const shift = new Date(seedToday).getTime() - Date.now()
  const RealDate = Date
  class SeedDate extends RealDate {
    constructor(...args) {
      if (args.length === 0) super(RealDate.now() + shift)
      else super(...args)
    }
    static now() {
      return super.now() + shift
    }
  }
  window.Date = SeedDate
  const probe = { events: [], longTasks: [] }
  new PerformanceObserver((list) => {
    for (const entry of list.getEntries()) {
      probe.events.push({
        name: entry.name,
        id: entry.interactionId,
        start: entry.startTime,
        duration: entry.duration,
      })
    }
  }).observe({ type: 'event', durationThreshold: 16, buffered: true })
  new PerformanceObserver((list) => {
    for (const entry of list.getEntries()) {
      probe.longTasks.push({ start: entry.startTime, duration: entry.duration })
    }
  }).observe({ type: 'longtask', buffered: true })
  // Resolves once the frame after `predicate` turns true has been painted.
  probe.paintedWhen = (predicate) =>
    new Promise((resolve) => {
      const check = () => {
        if (!predicate()) {
          requestAnimationFrame(check)
          return
        }
        requestAnimationFrame(() => {
          const channel = new MessageChannel()
          channel.port1.onmessage = () => resolve(performance.now())
          channel.port2.postMessage(null)
        })
      }
      check()
    })
  // Opacity counts: a note held back until its editor is whole
  // (editor/note-arrival) is drawn, but not on screen yet.
  probe.showing = (snippet) => () =>
    [...document.querySelectorAll('.ProseMirror')].some(
      (editor) =>
        editor.checkVisibility({ opacityProperty: true }) && editor.textContent.includes(snippet),
    )
  window.__perf = probe
}

/** The first plain words of a note's body, to recognise it on screen. */
function snippetOf(markdown) {
  const body = markdown.replace(/^---\n[\s\S]*?\n---\n/, '')
  const match = /^(?:- )?([A-Z][a-z]+(?: [a-z]+){3})/m.exec(body)
  if (match === null) throw new Error('no plain sentence to recognise the note by')
  return match[1]
}

function median(values) {
  const sorted = [...values].sort((left, right) => left - right)
  return sorted[Math.floor((sorted.length - 1) / 2)]
}

function percentile(values, fraction) {
  const sorted = [...values].sort((left, right) => left - right)
  return sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * fraction))]
}

// ---- one measured session --------------------------------------------------
// Each scenario takes the page and a `record(metric, ms)` sink.

/** Opens the seeded vault, waits for the index, and picks the notes to use. */
async function openVault(page) {
  await page.addInitScript(installProbes, SEED_TODAY)
  page.on('pageerror', (error) => console.error('pageerror', String(error).slice(0, 300)))
  await page.goto(`${BASE}?seed=obsidian`)
  // Indexed: every note the store lists is in the index, and the main
  // thread has been free of long tasks for three seconds.
  await page.waitForFunction(
    () => {
      const dev = window.__koreDev
      if (dev === undefined) return false
      const indexed = dev.query('select count(*) as count from notes', [])[0].count
      const last = window.__perf.longTasks.at(-1)
      const quiet = last === undefined || performance.now() - (last.start + last.duration) > 3000
      return indexed >= dev.files.list().length && quiet
    },
    undefined,
    { timeout: 300000, polling: 1000 },
  )
  // The seed's huge note (~280k characters) is by far its longest; the
  // runner-up is an ordinary long note (~12k).
  const notes = await page.evaluate((samples) => {
    const dev = window.__koreDev
    const plain = dev.query(
      "select path from notes where kind = 'note' and path like 'Knowledge/%' order by path limit ?",
      [samples],
    )
    const longest = dev.query(
      "select n.path from notes n join note_text t on t.note_path = n.path where n.kind = 'note' order by length(t.text) desc limit 2",
      [],
    )
    return [...plain, ...longest].map(({ path }) => ({ path, markdown: dev.files.read(path) }))
  }, SAMPLES)
  const recognisable = notes.map((note) => ({ ...note, snippet: snippetOf(note.markdown) }))
  const [hugeNote, longNote] = recognisable.slice(SAMPLES)
  return { plain: recognisable.slice(0, SAMPLES), longNote, hugeNote }
}

/** Opens a note through a `kore://` link; resolves with the time to paint it. */
function openNote(page, note) {
  return page.evaluate(async ({ path, snippet }) => {
    const start = performance.now()
    window.__koreDev.openLink(`kore://note/${encodeURIComponent(path)}`)
    return (await window.__perf.paintedWhen(window.__perf.showing(snippet))) - start
  }, note)
}

const settle = (page) => page.waitForTimeout(1500)

/** Note open, a fresh note each sample; each open also leaves a tab. */
async function noteOpens(page, record, notes) {
  for (const note of notes) {
    record('noteOpen', await openNote(page, note))
    await settle(page)
  }
}

/** Tab switch: click back through the tabs `noteOpens` left. */
async function tabSwitches(page, record, notes) {
  for (const note of notes.toReversed()) {
    const tab = page.locator(`[role="tab"][data-tab-key="note:${note.path}"]`).first()
    const [elapsed] = await Promise.all([
      page.evaluate(
        (snippet) =>
          new Promise((resolve) => {
            window.addEventListener(
              'pointerdown',
              (event) => {
                void window.__perf
                  .paintedWhen(window.__perf.showing(snippet))
                  .then((end) => resolve(end - event.timeStamp))
              },
              { capture: true, once: true },
            )
          }),
        note.snippet,
      ),
      tab.click(),
    ])
    record('tabSwitch', elapsed)
    await settle(page)
  }
}

/** Huge note open: away and back, so every sample builds the document anew. */
async function hugeNoteOpens(page, record, hugeNote, elsewhere) {
  for (const note of elsewhere.slice(0, 3)) {
    record('hugeNoteOpen', await openNote(page, hugeNote))
    await settle(page)
    await openNote(page, note)
    await settle(page)
  }
}

/**
 * Three bursts of typing at human speed: each burst's median keystroke goes
 * to `keystrokeMetric`, and the longest block in the quiet after it, where
 * the save lands, to `saveMetric` when given.
 */
async function typing(page, record, note, keystrokeMetric, saveMetric) {
  await openNote(page, note)
  await settle(page)
  // At the very start of the line: the snippet's plain words, never a link.
  await page
    .locator('.ProseMirror:visible p')
    .filter({ hasText: note.snippet })
    .first()
    .click({ position: { x: 2, y: 8 } })
  for (let burst = 0; burst < 3; burst += 1) {
    const from = await page.evaluate(() => performance.now())
    for (const key of TYPED) {
      await page.keyboard.press(key === ' ' ? 'Space' : key)
      await page.waitForTimeout(90)
    }
    const typedAt = await page.evaluate(() => performance.now())
    await page.waitForTimeout(3000)
    const { durations, blocks } = await page.evaluate(
      ({ from, typedAt }) => {
        const perInteraction = new Map()
        for (const entry of window.__perf.events) {
          if (
            entry.start >= from &&
            entry.start <= typedAt &&
            entry.id > 0 &&
            entry.name.startsWith('key')
          ) {
            perInteraction.set(
              entry.id,
              Math.max(perInteraction.get(entry.id) ?? 0, entry.duration),
            )
          }
        }
        return {
          durations: [...perInteraction.values()],
          blocks: window.__perf.longTasks
            .filter((task) => task.start >= typedAt)
            .map((task) => task.duration),
        }
      },
      { from, typedAt },
    )
    // Event Timing reports only interactions of 16 ms or more; the rest
    // count as 16 (an upper bound), so the median never flatters.
    const padded = [...durations, ...Array(Math.max(0, TYPED.length - durations.length)).fill(16)]
    record(keystrokeMetric, median(padded))
    if (saveMetric !== undefined) record(saveMetric, Math.max(0, ...blocks))
  }
  const saved = await page.evaluate(
    ({ path, typed }) => String(window.__koreDev.files.read(path)).includes(typed.trim()),
    { path: note.path, typed: TYPED },
  )
  if (!saved) {
    await page.screenshot({ path: `${OUT_DIR}perf-failure.png` })
    throw new Error(`typing into ${note.path} never reached the file`)
  }
}

/**
 * Three passes of wheel scrolling under a resting pointer, each pass's 95th
 * percentile frame to `metric`. `stepPx` alternates direction when `turn`
 * is set, so a single long note is scrolled down and back up.
 */
async function scrollPasses(page, record, metric, { stepPx, turn = false }) {
  await page.mouse.move(720, 450)
  for (let pass = 0; pass < 3; pass += 1) {
    await page.evaluate(() => {
      const frames = []
      let last = performance.now()
      window.__perf.frames = frames
      window.__perf.framing = true
      const tick = (now) => {
        frames.push(now - last)
        last = now
        if (window.__perf.framing) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    })
    const delta = turn && pass % 2 === 1 ? -stepPx : stepPx
    for (let step = 0; step < 30; step += 1) {
      await page.mouse.wheel(0, delta)
      await page.waitForTimeout(40)
    }
    const frames = await page.evaluate(() => {
      window.__perf.framing = false
      return window.__perf.frames.slice(1)
    })
    record(metric, percentile(frames, 0.95))
    await page.waitForTimeout(1500)
  }
}

/**
 * Daily scroll: three passes of wheel scrolling down the continuous stream.
 * The default one-day page scrolls like any note (noteScrollFrame covers
 * that), so the gate switches to the stream: the heaviest daily surface.
 */
async function dailyScroll(page, record) {
  await page.getByRole('button', { name: 'Search', exact: true }).click()
  const palette = page.getByRole('dialog', { name: 'Command palette' })
  await palette.getByPlaceholder('Search notes, or > for commands…').fill('>Open settings')
  await palette.getByText('Open settings', { exact: true }).click()
  await page.getByRole('button', { name: 'Writing', exact: true }).click()
  await page.getByRole('radio', { name: /Continuous/ }).check()
  await page.getByRole('button', { name: 'Close settings' }).click()
  await page.evaluate(() => window.__koreDev.openLink('kore://today'))
  await page.waitForTimeout(3000)
  await scrollPasses(page, record, 'dailyScrollFrame', { stepPx: 400 })
}

/**
 * Long note scroll with the caret in it, the way a note is read after
 * writing in it: every React update anywhere in the app, the outline's
 * current section and every hover under the pointer run against the whole
 * focused document (Mario, 2026-11-30: stutter scrolling long notes).
 */
async function noteScroll(page, record, note) {
  await openNote(page, note)
  await settle(page)
  await page
    .locator('.ProseMirror:visible p')
    .filter({ hasText: note.snippet })
    .first()
    .click({ position: { x: 2, y: 8 } })
  await settle(page)
  await scrollPasses(page, record, 'noteScrollFrame', { stepPx: 120, turn: true })
}

/** One full pass over every scenario on a fresh page: metric → samples. */
async function measure(browser) {
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
  page.setDefaultTimeout(60000)
  const { plain, longNote, hugeNote } = await openVault(page)
  const cdp = await page.context().newCDPSession(page)
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: BUDGETS.cpuThrottle })

  const samples = {}
  const record = (metric, value) => {
    ;(samples[metric] ??= []).push(value)
  }
  await noteOpens(page, record, plain)
  await tabSwitches(page, record, plain)
  await hugeNoteOpens(page, record, hugeNote, plain)
  await typing(page, record, longNote, 'keystroke', 'saveBlock')
  await typing(page, record, hugeNote, 'hugeNoteKeystroke')
  await noteScroll(page, record, hugeNote)
  await dailyScroll(page, record)

  await page.screenshot({ path: `${OUT_DIR}perf-last.png` })
  await page.close()
  return Object.fromEntries(
    Object.entries(samples).map(([metric, values]) => [metric, { median: median(values), values }]),
  )
}

// ---- verdict ---------------------------------------------------------------
function report(attempts) {
  const rows = Object.entries(BUDGETS.metrics).map(([name, { label, budgetMs, targetMs }]) => {
    const medians = attempts.map((attempt) => attempt[name]?.median ?? Infinity)
    const best = Math.min(...medians)
    return { name, label, budgetMs, targetMs, best, medians, ok: best <= budgetMs }
  })
  const lines = [
    `| Metric | Median (ms) | Budget (ms) | Target (ms) | |`,
    `| --- | ---: | ---: | ---: | --- |`,
    ...rows.map(
      (row) =>
        `| ${row.label} | ${row.medians.map((value) => value.toFixed(0)).join(' → ')} | ${row.budgetMs} | ${row.targetMs} | ${row.ok ? 'ok' : '**over budget**'} |`,
    ),
  ]
  const table = lines.join('\n')
  console.log(table)
  if (process.env['GITHUB_STEP_SUMMARY']) {
    appendFileSync(
      process.env['GITHUB_STEP_SUMMARY'],
      `## Performance gate (CPU ${BUDGETS.cpuThrottle}x, seed=obsidian)\n\n${table}\n`,
    )
  }
  return rows
}

mkdirSync(OUT_DIR, { recursive: true })
let exitCode = 0
let browser
try {
  await waitForServer()
  const explicit = process.env['KORE_E2E_CHROMIUM']
  const prebaked = '/opt/pw-browsers/chromium'
  const executablePath = explicit ?? (existsSync(prebaked) ? prebaked : undefined)
  browser = await chromium.launch(executablePath ? { executablePath } : {})
  const attempts = [await measure(browser)]
  let rows = report(attempts)
  if (rows.some((row) => !row.ok)) {
    console.log('Over budget; measuring once more on a fresh page.')
    attempts.push(await measure(browser))
    rows = report(attempts)
  }
  writeFileSync(`${OUT_DIR}perf.json`, JSON.stringify({ budgets: BUDGETS, attempts }, null, 1))
  const over = rows.filter((row) => !row.ok)
  if (over.length > 0) {
    console.error(`Performance gate failed: ${over.map((row) => row.label).join(', ')}`)
    exitCode = 1
  }
} catch (error) {
  console.error(error)
  exitCode = 1
} finally {
  await browser?.close()
  stopServer()
}
process.exit(exitCode)

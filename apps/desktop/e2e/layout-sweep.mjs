// Opens every page of both trees (Mac and iPhone) on the dev bridge, at narrow
// and wide sizes, and holds each to the rules in layout-rules.mjs.
//
//   node e2e/layout-sweep.mjs [--update]
//
// Problems already there are listed in layout-known.json. One that is fixed must
// leave the list, so it can't come back: `--update` drops it, and adds nothing.
import { spawn } from 'node:child_process'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { chromium } from 'playwright'
import { findLayoutProblems } from './layout-rules.mjs'

const PORT = process.env['E2E_PORT'] ?? '5197'
const APP_DIR = process.env['SWEEP_APP'] ?? fileURLToPath(new URL('..', import.meta.url))
const BASE = `http://127.0.0.1:${PORT}/`
const KNOWN = new URL('./layout-known.json', import.meta.url)
const SIZES = {
  mac: [
    { width: 760, height: 620 },
    { width: 1280, height: 820 },
  ],
  iphone: [
    { width: 320, height: 568 },
    { width: 393, height: 852 },
  ],
}

const SETTINGS_ROWS = [
  'Sync',
  'AI in Kore',
  'Connect Agents',
  'Connected apps',
  'Appearance',
  'Writing',
  'About',
]

const server = spawn(
  'pnpm',
  ['exec', 'vite', '--port', PORT, '--strictPort', '--host', '127.0.0.1'],
  {
    cwd: APP_DIR,
    stdio: 'ignore',
    detached: true,
  },
)
function stopServer() {
  try {
    process.kill(-server.pid, 'SIGTERM')
  } catch {
    // already gone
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
  throw new Error(`dev server did not come up on ${BASE}`)
}

/** Pages that must be among those opened: without them the sweep looked at nothing. */
const MUST_OPEN = [
  'mac | Tasks',
  'mac | Settings, Appearance',
  'iphone | Daily',
  'iphone | Tasks',
  'iphone | Settings, Writing',
]

const found = new Map()
const swept = new Set()
function note(app, name, rule, where, size) {
  const key = `${app} | ${name} | ${rule} | ${where}`
  if (!found.has(key)) found.set(key, `${size.width}x${size.height}`)
}
async function sweep(page, app, name, size) {
  await page.waitForTimeout(700)
  swept.add(`${app} | ${name}`)
  const problems = await page.evaluate(findLayoutProblems, { touch: app === 'iphone' })
  for (const { rule, where } of problems) note(app, name, rule, where, size)
}

/** Clicks each of `names` in the control group `group`, and sweeps what opens. */
async function eachOf(page, group, visit) {
  const items = group.locator('button, a, [role="tab"]')
  await items.first().waitFor()
  const names = await items.evaluateAll((all) =>
    all.map((item) => (item.getAttribute('aria-label') ?? item.innerText).trim().split('\n')[0]),
  )
  for (const [index, name] of names.entries()) {
    const item = items.nth(index)
    if (!name || !(await item.isVisible())) continue
    await item.click({ timeout: 5000 })
    await visit(name)
  }
}

async function sweepSettings(page, app, size) {
  const visit = (name) => sweep(page, app, `Settings, ${name}`, size)
  if (app === 'mac') {
    await page.keyboard.press('Meta+,')
    const settings = page.getByRole('dialog', { name: 'Settings' })
    await settings.waitFor()
    await eachOf(page, settings.getByRole('navigation', { name: 'Settings pages' }), visit)
    return
  }
  await page.reload()
  await page.getByRole('button', { name: 'Settings', exact: true }).first().click()
  await visit('start')
  for (const name of ['Dev Graph', ...SETTINGS_ROWS]) {
    await page
      .getByRole('button', { name: new RegExp(`^${name}`) })
      .last()
      .click()
    await visit(name)
    await page.getByRole('button', { name: 'Back', exact: true }).last().click()
    await page.waitForTimeout(500)
  }
}

/**
 * The strip that drags the window on a Mac (`WindowDragRegion`), which only
 * the installed app draws: a control under it never gets its click.
 */
function layDragStrip() {
  const strip = document.createElement('div')
  strip.style.cssText = 'position: fixed; inset: 0 0 auto; height: 28px; z-index: 40'
  document.body.prepend(strip)
}

/**
 * The day the pages open on. The demo notes follow today, so the Daily shows
 * other rows from one weekday to the next, and the known problems with them.
 */
const DAY = '2026-12-29T10:00:00'

/** The page's dates start from `day` and go on from there; its timers are the real ones. */
function openOn(day) {
  const { now } = Date
  const shift = new Date(day).getTime() - now()
  globalThis.Date = class extends Date {
    constructor(...parts) {
      super(...(parts.length > 0 ? parts : [now() + shift]))
    }
    static now() {
      return now() + shift
    }
  }
}

/** The app opened in `page`, and its navigation. */
async function openApp(page, app) {
  await page.addInitScript(openOn, DAY)
  await page.goto(app === 'iphone' ? `${BASE}?platform=ios` : BASE)
  const nav = page.getByRole('navigation').first()
  await nav.waitFor({ timeout: 60_000 })
  if (app === 'mac') await page.evaluate(layDragStrip)
  return nav
}

/** Both apps opened once: a cold dev server reloads the first page it serves. */
async function warmUp() {
  for (const app of Object.keys(SIZES)) {
    const page = await browser.newPage()
    await openApp(page, app)
    await page.waitForTimeout(5000)
    await page.close()
  }
}

/** Every page of one app in a window of one size. */
async function sweepApp(app, size) {
  const page = await browser.newPage({
    viewport: size,
    reducedMotion: 'reduce',
    hasTouch: app === 'iphone',
  })
  page.on('pageerror', (error) =>
    note(app, 'any page', 'error thrown', error.message.slice(0, 80), size),
  )
  const nav = await openApp(page, app)
  await page.waitForTimeout(2500)
  await eachOf(page, nav, (name) => sweep(page, app, name, size))
  await sweepSettings(page, app, size)
  await page.close()
}

const prebaked = '/opt/pw-browsers/chromium'
const executablePath =
  process.env['KORE_E2E_CHROMIUM'] ?? (existsSync(prebaked) ? prebaked : undefined)
let browser
try {
  await waitForServer()
  browser = await chromium.launch(executablePath ? { executablePath } : {})
  await warmUp()
  await Promise.all(
    Object.entries(SIZES).flatMap(([app, sizes]) => sizes.map((size) => sweepApp(app, size))),
  )
} finally {
  await browser?.close()
  stopServer()
}

const problems = [...found.keys()].toSorted()
if (process.env['SWEEP_OUT']) writeFileSync(process.env['SWEEP_OUT'], problems.join('\n') + '\n')
const known = JSON.parse(readFileSync(KNOWN, 'utf8'))
const fresh = problems.filter((problem) => !known.includes(problem))
const gone = known.filter((problem) => !found.has(problem))
const unopened = MUST_OPEN.filter((name) => !swept.has(name))
for (const problem of fresh) console.error(`${problem}  (${found.get(problem)})`)
for (const name of unopened) console.error(`${name}: the sweep never got there`)
if (process.argv.includes('--update')) {
  const left = known.filter((problem) => found.has(problem))
  writeFileSync(KNOWN, `${JSON.stringify(left, null, 2)}\n`)
} else if (gone.length > 0) {
  console.error(`Fixed, so take them off the list with --update:\n${gone.join('\n')}`)
  process.exitCode = 1
}
console.log(`layout sweep: ${swept.size} pages, ${problems.length} problems, ${fresh.length} new`)
if (fresh.length > 0 || unopened.length > 0) process.exitCode = 1

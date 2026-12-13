// Temporary probe: what opening and closing menus and dialogs costs on a long note.
// For every frame: the pending style+layout (forced at the start of the frame's
// rAF), the rest of the frame (other rAF work, then style, layout, paint), the
// gap to the next frame, and every script entry over 3 ms (microtasks included).
// Usage: BASE=... [ENGINE=webkit|chromium] [TARGETS=long,work120] [MENUS=tabs,folder,block,palette,none] [REPEAT=3] node menus-probe.mjs
import { fileURLToPath } from 'node:url'
import { chromium, webkit, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'

const HERE = fileURLToPath(new URL('.', import.meta.url))
const engineName = process.env.ENGINE ?? 'webkit'
const TARGETS = (process.env.TARGETS ?? 'long,work120').split(',')
const MENUS = (process.env.MENUS ?? 'none,tabs,folder,block,palette').split(',')
const REPEAT = Number(process.env.REPEAT ?? 3)
const PATHS = {
  short: 'Input/Readwise/Articles/Velocity Chochomi Samika Norruka Martorti 250.md',
  long: 'Input/Readwise/Books/The Long Import.md',
  work120: 'Input/Readwise/Articles/Galhanlo Kelbrami Voice Fenzeti Chozeka 375.md',
}

const browser = await (engineName === 'chromium' ? chromium : webkit).launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: 'no-preference' })
await context.addInitScript(() => {
  const getItem = Storage.prototype.getItem
  Storage.prototype.getItem = function (key) {
    return String(key).startsWith('kore.vault-compat.offered:') ? '1' : getItem.call(this, key)
  }
})
await context.addInitScript({ path: `${HERE}js-accounting.js` })
await context.addInitScript({ path: `${HERE}layout-reads.js` })
const page = await context.newPage()
page.setDefaultTimeout(60000)
await openVault(page)
if (TARGETS.includes('work120')) {
  await page.evaluate(({ path, text }) => window.__koreDev.files.write(path, text), { path: PATHS.work120, text: SYNTH[0].text })
  await page.waitForTimeout(3000)
}
await page.evaluate(() => {
  const frames = []
  window.__anatomy = frames
  const channel = new MessageChannel()
  let current = null
  channel.port1.onmessage = () => {
    if (current !== null && current.after === undefined) current.after = performance.now()
  }
  const tick = (now) => {
    const start = performance.now()
    document.documentElement.getBoundingClientRect()
    current = { vsync: now, start, forced: performance.now() - start }
    frames.push(current)
    if (frames.length > 4000) frames.splice(0, 2000)
    channel.port2.postMessage(0)
    requestAnimationFrame(tick)
  }
  requestAnimationFrame(tick)
})

const visibleMenu = () => page.locator('[role=menu]:visible, [role=dialog]:visible').first()
const noteBody = () => page.locator('.kore-swipe-page:not([inert]) .ProseMirror').first()

async function open(menu) {
  if (menu === 'none') {
    // A click that opens nothing: what any click costs on this note.
    await noteBody().locator('p').nth(6).click()
    return
  }
  if (menu === 'tabs') await page.getByRole('button', { name: 'List open tabs' }).click()
  else if (menu === 'folder') await page.locator('#workspace-sidebar').getByText('Input', { exact: true }).first().click({ button: 'right' })
  else if (menu === 'palette') await page.getByRole('button', { name: 'Search', exact: true }).first().click()
  else if (menu === 'block') {
    await noteBody().locator('p').nth(3).hover()
    await page.waitForTimeout(300)
    await page.locator('.kore-swipe-page:not([inert]) [data-testid="block-handle-drag"]').first().click()
  }
  await visibleMenu().waitFor({ timeout: 5000 })
}

async function close(menu) {
  if (menu === 'none') return
  await page.keyboard.press('Escape')
  await page
    .waitForFunction(() => [...document.querySelectorAll('[role=menu],[role=dialog]')].every((m) => !m.checkVisibility()), undefined, { timeout: 5000 })
    .catch(() => console.log(`  (${menu} still visible after Escape)`))
}

const summarize = (from, to) =>
  page.evaluate(
    ({ from, to }) => {
      const frames = window.__anatomy.filter((f) => f.start >= from && f.start <= to)
      let worst = 0
      let over34 = 0
      let restSum = 0
      let forcedWorst = 0
      for (let i = 0; i < frames.length; i++) {
        const f = frames[i]
        const next = frames[i + 1] ?? window.__anatomy[window.__anatomy.indexOf(f) + 1]
        const gap = next ? next.start - f.start : 0
        worst = Math.max(worst, gap)
        if (gap > 34) over34++
        const rest = f.after === undefined ? 0 : f.after - f.start - f.forced
        if (rest > 8) restSum += rest
        forcedWorst = Math.max(forcedWorst, f.forced)
      }
      const scripts = window.__js
        .filter((j) => j.start >= from && j.start <= to && j.dur > 3 && !String(j.what).startsWith('tick'))
        .map((j) => `${j.dur.toFixed(0)}ms ${j.kind} ${String(j.what).slice(0, 60)}`)
      const reads = window.__reads
        .filter((r) => r.at >= from && r.at <= to)
        .map((r) => `${r.dur.toFixed(0)}ms ${r.what} <- ${r.stack}`)
      return { worst: Math.round(worst), over34, restSum: Math.round(restSum), forcedWorst: +forcedWorst.toFixed(1), scripts, reads }
    },
    { from, to },
  )

for (const target of TARGETS) {
  const path = PATHS[target]
  await page.evaluate((p) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`), path)
  await settled(page, 800)
  await page.waitForTimeout(2000)
  const nodes = await page.evaluate(() => ({
    all: document.querySelectorAll('*').length,
    note: document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror')?.querySelectorAll('*').length ?? 0,
  }))
  console.log(`\n=== ${engineName} ${target}: ${path} (${nodes.note} nodes in the note, ${nodes.all} in the page)`)
  for (const menu of MENUS) {
    for (let round = 0; round < REPEAT; round++) {
      try {
        await page.waitForTimeout(600)
        await page.evaluate(() => {
          window.__js.length = 0
          window.__jsOn = true
          window.__reads.length = 0
          window.__readsOn = true
        })
        const t0 = await page.evaluate(() => performance.now())
        await open(menu)
        await page.waitForTimeout(600)
        const t1 = await page.evaluate(() => performance.now())
        await close(menu)
        await page.waitForTimeout(600)
        const t2 = await page.evaluate(() => performance.now())
        const opened = await summarize(t0, t1)
        const closed = await summarize(t1, t2)
        await page.evaluate(() => {
          window.__jsOn = false
          window.__readsOn = false
        })
        console.log(
          `${menu.padEnd(8)} #${round + 1}  open: worst frame ${opened.worst} ms, frames over 34 ms ${opened.over34}, engine work after rAF ${opened.restSum} ms, pending style+layout worst ${opened.forcedWorst} ms | close: worst ${closed.worst} ms, over 34 ${closed.over34}, engine ${closed.restSum} ms, pending worst ${closed.forcedWorst} ms`,
        )
        for (const s of opened.scripts) console.log(`      open  ${s}`)
        for (const s of closed.scripts) console.log(`      close ${s}`)
        for (const r of opened.reads) console.log(`      open  READ ${r}`)
        for (const r of closed.reads) console.log(`      close READ ${r}`)
      } catch (error) {
        console.log(`${menu} #${round + 1} failed: ${String(error).split('\n')[0]}`)
        await page.keyboard.press('Escape').catch(() => {})
      }
    }
  }
}
await browser.close()

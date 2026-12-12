// Temporary probe: the same question as arrival-frames.mjs on the iPhone interface (`?platform=ios` over the
// dev bridge, in a phone-sized window): does a note that opens from the list show up whole, and does it show
// up at all? Six notes are opened, each by a tap on its row in All notes.
import { webkit, chromium, BASE } from './lib.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
const LABEL = process.env.LABEL ?? ''
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const context = await browser.newContext({ viewport: { width: 393, height: 852 }, hasTouch: true })
const page = await context.newPage()
page.setDefaultTimeout(180000)
const errors = []
page.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
await page.goto(`${BASE}?seed=obsidian&platform=ios`)
await page.waitForFunction(
  () => {
    const dev = window.__koreDev
    return (
      dev !== undefined &&
      dev.query('select count(*) as count from notes', [])[0].count >= dev.files.list().length
    )
  },
  undefined,
  { timeout: 300000, polling: 1000 },
)
await page.waitForTimeout(2000)
// A row of the list: the button that covers it (its swipe actions sit behind).
const rows = page.locator('button.absolute.inset-0.text-left')
await page.getByRole('button', { name: 'Notes', exact: true }).click()
await page.getByRole('button', { name: /^All notes/ }).click()
await rows.first().waitFor()
await page.waitForTimeout(800)

/** Watch every frame until `stop()`: is a note's body on screen, with its name, and where. */
const watch = () =>
  page.evaluate(() => {
    const log = (window.__arrival = { start: performance.now(), frames: [], on: true })
    const beacon = document.body.appendChild(document.createElement('div'))
    beacon.style.cssText =
      'position:fixed;left:-99px;top:0;width:1px;height:1px;pointer-events:none'
    let frameAt = 0
    // The editors of the notes opened before this one: a screen that was left can still be in the page.
    const earlier = new WeakSet(document.querySelectorAll('.ProseMirror.kore-note-surface'))
    new ResizeObserver(() => {
      if (!log.on) return
      // The note this tap opened: the last new editor that is laid out inside the window.
      const editor = [...document.querySelectorAll('.ProseMirror.kore-note-surface')]
        .filter((candidate) => {
          const rect = candidate.getBoundingClientRect()
          return (
            !earlier.has(candidate) && rect.width > 0 && rect.left >= 0 && rect.left < innerWidth
          )
        })
        .at(-1)
      const body =
        editor === undefined
          ? undefined
          : [...editor.children].find((child) => !child.classList.contains('kore-inline-title'))
      const seen =
        body !== undefined &&
        editor.checkVisibility({ opacityProperty: true, visibilityProperty: true })
      log.frames.push({
        t: Math.round(frameAt - log.start),
        body: body !== undefined,
        seen,
        name: editor?.querySelector('.kore-inline-title') != null,
        top: seen ? Math.round(body.getBoundingClientRect().top) : null,
        held: document.querySelector('[data-note-arriving]') !== null,
      })
    }).observe(beacon)
    const tick = (now) => {
      if (!log.on) {
        beacon.remove()
        return
      }
      frameAt = now
      beacon.style.height = beacon.style.height === '1px' ? '2px' : '1px'
      requestAnimationFrame(tick)
    }
    requestAnimationFrame(tick)
  })
const stop = () =>
  page.evaluate(() => {
    window.__arrival.on = false
    return window.__arrival.frames
  })

const results = []
async function measure(how, open) {
  await watch()
  await open()
  // The first note also loads the editor's code: wait for the note, then for it to rest.
  await page
    .waitForFunction(
      () => {
        const last = window.__arrival.frames.at(-1)
        return last !== undefined && last.seen && !last.held
      },
      undefined,
      { timeout: 15000, polling: 100 },
    )
    .catch(() => {})
  await page.waitForTimeout(1200)
  const frames = await stop()
  const seen = frames.filter((frame) => frame.seen)
  const last = frames.at(-1)
  const named = seen.some((frame) => frame.name)
  results.push({
    how,
    frames: frames.length,
    // In the page, seen or not: when the editor was mounted, and when its second drawing added the name.
    mounted: frames.find((frame) => frame.body)?.t ?? null,
    named: frames.find((frame) => frame.name)?.t ?? null,
    heldFrames: frames.filter((frame) => frame.held).length,
    firstSeen: seen[0]?.t ?? null,
    whole: seen.find((frame) => frame.name)?.t ?? null,
    visibleAtEnd: last?.seen === true && last.held === false,
    bodyBeforeName: named ? seen.filter((frame) => !frame.name).length : 0,
    moved: new Set(seen.map((frame) => frame.top)).size > 1,
  })
  console.log(JSON.stringify(results.at(-1)))
  // The Back of the screen on top: the list underneath has one too.
  await page.evaluate(() => {
    const back = [...document.querySelectorAll('button[aria-label="Back"]')].find((button) => {
      const rect = button.getBoundingClientRect()
      const center = document.elementFromPoint(
        rect.left + rect.width / 2,
        rect.top + rect.height / 2,
      )
      return rect.width > 0 && button.contains(center)
    })
    back?.click()
  })
  await page.waitForTimeout(1000)
}
for (let row = 0; row < 6; row += 1) {
  await measure('tap', () => rows.nth(row).click())
}
const firsts = results
  .filter((r) => r.whole !== null)
  .map((r) => r.whole)
  .sort((a, b) => a - b)
console.log(
  `=== mobile arrival ${LABEL} (${ENGINE}): opened ${results.length}, on screen at the end ${results.filter((r) => r.visibleAtEnd).length}, with a frame of the body before its name ${results.filter((r) => r.bodyBeforeName > 0).length}, body moved after it was seen ${results.filter((r) => r.moved).length}, median open-to-whole ${firsts[Math.floor((firsts.length - 1) / 2)]} ms, page errors ${errors.length}${errors.length ? ': ' + errors.slice(0, 3).join(' | ') : ''}`,
)
await browser.close()

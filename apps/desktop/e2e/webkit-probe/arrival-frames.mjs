// Temporary probe: what each frame holds while a note without a `#` title line opens for the first time.
// Is the body ever on screen without the note's name above it, and does the body move once it is seen?
// Read from the page in every frame, so it works in WebKit, which has no screencast. The read runs in a
// ResizeObserver callback, the last script of a frame before it is painted: the app places the note's fields
// in an animation callback of its own, and a read in an earlier one sees a layout the frame never paints.
import { webkit, chromium, openVault, settled } from './lib.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
const COUNT = Number(process.env.COUNT ?? 6)
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage()
page.setDefaultTimeout(180000)
await openVault(page)
const notes = await page.evaluate((count) => {
  const dev = window.__koreDev
  const rows = dev.query("select path from notes where kind = 'note' order by path", [])
  const out = []
  for (const { path } of rows) {
    const text = String(dev.files.read(path))
    const body = text.replace(/^---\n[\s\S]*?\n---\n/, '')
    // No `#` title line, and enough body to see: the name is drawn from the file name.
    if (/^\s*# /.test(body) || body.trim().length < 400 || body.length > 20000) continue
    out.push({ path, chars: body.length })
    if (out.length === count) break
  }
  return out
}, COUNT)
const results = []
for (const note of notes) {
  // From a page with no note on it, so the editor that shows up is the opening note's.
  await page.getByRole('button', { name: 'All notes', exact: true }).first().click()
  await settled(page, 400)
  await page.waitForTimeout(300)
  await page.evaluate((path) => {
    const log = (window.__arrival = { start: performance.now(), frames: [], on: true })
    // Resized in every animation callback, so its observer runs once per frame, after the frame's layout.
    const beacon = document.body.appendChild(document.createElement('div'))
    beacon.style.cssText =
      'position:fixed;left:-99px;top:0;width:1px;height:1px;pointer-events:none'
    let frameAt = 0
    new ResizeObserver(() => {
      if (!log.on) return
      const now = frameAt
      const editor = document.querySelector(
        '.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface',
      )
      const body =
        editor === null
          ? null
          : [...editor.children].find((child) => !child.classList.contains('kore-inline-title'))
      const seen =
        body != null && editor.checkVisibility({ opacityProperty: true, visibilityProperty: true })
      log.frames.push({
        t: Math.round(now - log.start),
        body: body != null,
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
    window.__koreDev.openLink(`kore://note/${encodeURIComponent(path)}`)
  }, note.path)
  await settled(page, 500)
  await page.waitForTimeout(400)
  const frames = await page.evaluate(() => {
    window.__arrival.on = false
    return window.__arrival.frames
  })
  const seen = frames.filter((frame) => frame.seen)
  const alone = seen.filter((frame) => !frame.name)
  const whole = seen.find((frame) => frame.name)
  const tops = [...new Set(seen.map((frame) => frame.top))]
  results.push({
    path: note.path.slice(0, 40),
    chars: note.chars,
    frames: frames.length,
    // In the page, seen or not: when the editor was mounted, and when its second drawing added the name.
    mounted: frames.find((frame) => frame.body)?.t ?? null,
    named: frames.find((frame) => frame.name)?.t ?? null,
    heldFrames: frames.filter((frame) => frame.held).length,
    firstSeen: seen[0]?.t ?? null,
    whole: whole?.t ?? null,
    bodyAlone: alone.length,
    bodyAloneAt: alone.map((frame) => frame.t),
    tops,
  })
  console.log(JSON.stringify(results.at(-1)))
}
const whole = results
  .filter((r) => r.whole !== null)
  .map((r) => r.whole)
  .sort((a, b) => a - b)
console.log(
  `=== arrival (${ENGINE}): notes ${results.length}, with a frame of the body without its name ${results.filter((r) => r.bodyAlone > 0).length}, body moved after it was seen ${results.filter((r) => r.tops.length > 1).length}, median open-to-whole ${whole[Math.floor((whole.length - 1) / 2)]} ms`,
)
await browser.close()

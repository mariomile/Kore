// The People page (skills/kore-pages/people.html) in a browser, with a made-up
// vault behind `kore`: who it lists, in what order, how a line is read by
// hand, keyboard and VoiceOver, and that notes stay text.
//
//   node live-page-people.mjs [folder for screenshots]
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { createRequire } from 'node:module'
import { join } from 'node:path'

const playwright = createRequire(import.meta.url)('playwright')
const read = (path) => readFileSync(join(import.meta.dirname, path), 'utf8')
const shots = process.argv[2]
const html = read('../../../skills/kore-pages/people.html')
const prelude = read('../KoreNative/Web/live-page.js')
const policy = [...read('../KoreNative/LivePages/LivePageFrame.swift').match(/static let policy = \[([\s\S]*?)\]\.joined/)[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]).join('; ')

const light = { surface: '#fff', text: '#17181c', 'text-secondary': '#6b6f76', 'text-muted': '#6f737b', active: 'rgba(18,19,23,.06)', 'line-strong': 'rgba(18,19,23,.13)', accent: '#4f46e5', 'accent-soft': '#e0e7ff' }
const dark = { surface: '#17171b', text: '#ededf0', 'text-secondary': '#9fa1a7', 'text-muted': '#8d8f97', active: 'rgba(255,255,255,.07)', 'line-strong': 'rgba(255,255,255,.14)', accent: '#7b7ef4', 'accent-soft': 'rgba(123,126,244,.16)' }

const TODAY = Date.parse('2026-12-22T12:00:00Z')
const day = (ago) => new Date(TODAY - ago * 864e5).toISOString().slice(0, 10)
/** [days ago, title or '' for a daily note, sentence, place] */
const person = (name, role, company, days) => ({
  note: { id: `People/${name}.md`, title: name, properties: { ...(role && { role }), ...(company && { company }) } },
  mentions: days.map(([ago, title, text, place = 'sentence']) => ({ day: day(ago), note: title ? `Meetings/${title} ${ago}.md` : `daily/${day(ago)}.md`, title: title || day(ago), daily: !title, place, text, at: ago })),
})
const people = [
  person('Ada Ferri', 'Designer', 'Studio Nord', [[176, 'Kickoff with Studio Nord', 'Ada wants one direction, not three to choose from.'], [161, 'Design review', 'She prefers the version with fewer colours.'], [147, 'Design review', 'The icons are done, the empty states are not.'], [131, '', 'Lunch with Ada, she may leave the studio in spring.'], [117, 'Design review', 'Ada asked for real content before the next round.'], [103, 'Design review', 'Approved the type scale.'], [88, '', 'Ada sent the final files.'], [74, 'Call with Ada', 'She will look for a developer for her own site.'], [41, 'Call with Ada', 'Ada is going freelance in January and wants to talk about working together, on something small at first and then on whatever comes after the holidays, if we both still like it.']]),
  person('Leo Conti', 'Founder', 'Passo', [[122, 'Intro call with Leo', 'Leo sells to small gyms, forty clients so far.'], [113, 'Call with Leo', 'He needs bookings before payments.'], [104, 'Call with Leo', 'Showed him the first flow, he got it at once.'], [92, 'Call with Leo', 'He pays two people to answer the phone.'], [83, 'Call with Leo', 'Asked for a price on the yearly plan.'], [74, '', 'Sent Leo the yearly price.'], [62, 'Call with Leo', 'He is testing it with three gyms.'], [34, 'Call with Leo', 'Leo will decide after the three gyms finish the trial.']]),
  person('Nadia Romano', 'Head of People', 'Lume', [[290, 'Workshop at Lume', 'Nadia had the best questions in the room.'], [262, '', 'Coffee with Nadia about the second workshop.'], [233, 'Workshop at Lume', 'She wants the managers in the next group.'], [205, 'Call with Nadia', 'Budget is approved for the autumn.'], [177, 'Workshop at Lume', 'Fourteen managers, two hours, no slides.'], [147, 'Call with Nadia', 'They still use the checklist every week.'], [119, 'Workshop at Lume', 'She asked for a version for new hires.'], [63, 'Call with Nadia', 'Nadia needs a proposal for the new hires before the end of the year.']]),
  person('Tom Weber', 'Product lead', 'Halde', [[318, 'Dinner in Milan', 'Tom is building a team of four.'], [251, 'Call with Tom', 'He moved the roadmap to outcomes and lost two weeks.'], [196, 'Call with Tom', 'Swapped notes on hiring the first designer.'], [139, 'Call with Tom', 'Tom offered to introduce me to their head of design.']]),
  person('Irene Sala', 'Investor', null, [[334, 'Call with Irene', 'She invests early and answers fast.'], [301, '', 'Sent Irene the short update.'], [272, 'Call with Irene', 'She asked for retention, not signups.'], [240, 'Weekly review', '', 'property']]),
  // Not late: often seen; twice the rhythm not over; three weeks not over.
  person('Often Seen', null, null, [[20, '', 'x'], [14, '', 'x'], [6, '', 'x']]),
  person('Slow Rhythm', null, null, [[200, '', 'x'], [150, '', 'x'], [100, '', 'x']]),
  person('Just Quiet', null, null, [[33, '', 'x'], [27, '', 'x'], [21, '', 'x']]),
]
const hostile = person('<img src=x onerror=window.hacked=1>', ['<b>Role</b>'], null, [[150, '<i>Call</i>', '<script>window.hacked=1</script> & co'], [140, '', 'x'], [130, '', 'x']])

let failures = 0
async function check(name, run) {
  try { await run(); console.log('ok   ' + name) } catch (error) { failures++; console.log(`FAIL ${name}\n     ${String(error.message).replaceAll('\n', '\n     ')}`) }
}

// The app runs its scripts once <html> exists; Playwright's own come before
// that, so here they are put at the top of the head. `?plain` is another app.
let scripts = ''
const server = createServer((request, response) => {
  response.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'content-security-policy': policy })
  response.end(request.url === '/?plain' ? html : html.replace('<head>', () => '<head>' + scripts))
})
const inline = (code) => `<script>${code.replaceAll('</script', '<\\/script')}</script>`
await new Promise((ready) => server.listen(0, '127.0.0.1', ready))
const url = `http://127.0.0.1:${server.address().port}/`
const browser = await playwright[process.env.PROBE_ENGINE ?? 'chromium'].launch()

async function open({ width = 390, height = 844, theme = light, size = 17, top = 0, items = people, beside = false, reading = false, error = null, absent = [], touch = false } = {}) {
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2, hasTouch: touch, colorScheme: theme === dark ? 'dark' : 'light' })
  const page = await context.newPage()
  const errors = []
  page.on('pageerror', (e) => errors.push(e.message))
  await page.clock.install({ time: new Date(TODAY) })
  const fake = ({ items, beside, reading, error, absent }) => {
    window.fake = { items, beside, reading, error, absent, asked: [], limit: 500 }
    window.webkit = { messageHandlers: { kore: { postMessage: async (json) => {
      const question = JSON.parse(json), fake = window.fake
      fake.asked.push(question)
      if (question.ask === 'open') return JSON.stringify({ beside: fake.beside })
      if (question.ask === 'failed') return '{}'
      if (fake.error) return JSON.stringify({ error: fake.error })
      const limit = Math.min(question.limit, fake.limit), end = question.after + limit
      return JSON.stringify({ items: fake.items.slice(question.after, end), total: fake.items.length, missing: [], absent: fake.absent, reading: fake.reading, ...(end < fake.items.length && { next: end }) })
    } } } }
  }
  const paint = ({ vars, scheme }) => { const style = document.documentElement.style; style.colorScheme = scheme; for (const [name, value] of Object.entries(vars)) style.setProperty('--kore-' + name, value) }
  const vars = { ...theme, size: size + 'px', font: 'Inter, -apple-system, system-ui, sans-serif', top: top + 'px' }
  scripts = inline(`(${fake})(${JSON.stringify({ items, beside, reading, error, absent })})`) + inline(prelude) + inline(`(${paint})(${JSON.stringify({ vars, scheme: theme === dark ? 'dark' : 'light' })})`)
  await page.goto(url)
  await page.waitForFunction(() => document.querySelector('#by').hidden === false || window.fake.asked.some((q) => q.ask === 'failed'))
  return { page, errors, asked: (kind) => page.evaluate((kind) => window.fake.asked.filter((q) => q.ask === kind), kind), close: () => context.close() }
}
const names = (page) => page.locator('.name strong').allTextContents()
const text = async (page) => (await page.locator('main').innerText()).replace(/\n+/g, '\n')
const said = (page, n = 0) => page.locator('.said span').nth(n).textContent()

await check('lists who is late, newest silence first, in two groups', async () => {
  const { page, errors, asked, close } = await open()
  assert.deepEqual(await names(page), ['Leo Conti', 'Ada Ferri', 'Nadia Romano', 'Tom Weber', 'Irene Sala'])
  assert.deepEqual(await page.locator('h2').allTextContents(), ['Slipping now', 'Quiet for months'])
  assert.equal(await page.locator('#status').textContent(), '5 people, quieter than usual.')
  assert.equal(await page.locator('.quiet').first().innerText(), '5 weeks\nusually every week')
  assert.equal(await page.locator('.name small').nth(1).textContent(), 'Designer, Studio Nord')
  assert.match(await said(page, 4), /^Weekly review$/)
  assert.deepEqual((await asked('mentions')).map(({ since, until, days }) => [since, until, days]), [['2025-12-22', '2026-12-22', 3]])
  assert.deepEqual(errors, [])
  await close()
})

await check('reads every page of a long answer, and says when it shows only some', async () => {
  const many = Array.from({ length: 230 }, (_, i) => person(`Person ${String(i).padStart(3, '0')}`, null, null, [[150, '', 'x'], [140, '', 'x'], [130, '', 'x']]))
  const { page, asked, close } = await open({ items: many })
  assert.equal(await page.locator('#status').textContent(), 'First 200 of 230 people, quieter than usual.')
  await page.evaluate(() => { window.fake.limit = 100; window.fake.items.pop(); window.fake.asked = []; dispatchEvent(new Event('kore-change')) })
  await page.waitForFunction(() => document.querySelector('#status').textContent.includes('229'))
  assert.equal((await asked('mentions')).length, 3)
  await close()
})

await check('says so when no one is late, and when the notes are still being read', async () => {
  const none = await open({ items: people.slice(5) })
  assert.equal(await text(none.page), 'People to get back to\nYou are up to date with everyone.\nMade by Claude. It only reads your notes.')
  await none.close()
  const reading = await open({ items: [], reading: true })
  assert.equal(await reading.page.locator('#status').textContent(), 'Still reading your notes.')
  await reading.close()
})

await check('a missing type reaches Kore as an error, not a blank page', async () => {
  const { page, asked, close } = await open({ error: { code: 'missing', name: 'person', message: 'The type “person” is no longer in this vault.' } })
  assert.deepEqual((await asked('failed')).map(({ message, refusal }) => [message, refusal]), [['The type “person” is no longer in this vault.', true]])
  assert.match(await text(page), /Nobody to show yet\./)
  assert.match(await page.locator('h1').textContent(), /People/)
  await close()
})

await check('a type of its mark that is gone is named, and the rest still shows', async () => {
  const { page, close } = await open({ absent: ['type “meeting”'] })
  assert.equal(await page.locator('.person').count(), 5)
  assert.match(await text(page), /type “meeting”/)
  await close()
})

await check('without Kore it says where to open it', async () => {
  const context = await browser.newContext(), page = await context.newPage()
  await page.goto(url + '?plain')
  assert.equal(await text(page), 'People to get back to\nThis page reads your notes. Open it in Kore to see it.')
  await context.close()
})

await check('words from notes stay text', async () => {
  const { page, close } = await open({ items: [hostile] })
  assert.equal(await page.evaluate(() => window.hacked), undefined)
  assert.deepEqual(await names(page), ['<img src=x onerror=window.hacked=1>'])
  await page.locator('.line').focus()
  await page.keyboard.press('Home')
  assert.equal(await said(page), '<script>window.hacked=1</script> & co')
  await close()
})

await check('a mouse passes over a line without leaving a mark, a click holds it, the page never moves', async () => {
  const { page, close } = await open({ width: 900, size: 14 })
  const line = page.locator('.line').nth(1), box = await line.boundingBox(), height = await page.evaluate(() => document.documentElement.scrollHeight)
  const last = await said(page, 1)
  await page.mouse.move(box.x + 6, box.y + box.height / 2)
  assert.equal(await said(page, 1), 'Ada wants one direction, not three to choose from.')
  assert.equal(await page.locator('.flag').nth(1).textContent(), '29 June')
  await page.mouse.move(box.x + 6, box.y + 300)
  assert.equal(await said(page, 1), last)
  await page.mouse.click(box.x + 6, box.y + box.height / 2)
  await page.mouse.move(box.x + 6, box.y + 300)
  assert.equal(await said(page, 1), 'Ada wants one direction, not three to choose from.')
  assert.equal(await page.evaluate(() => document.documentElement.scrollHeight), height)
  await close()
})

await check('keyboard and VoiceOver read a line as a slider', async () => {
  const { page, close } = await open()
  const line = page.locator('.line').first()
  await line.focus()
  await page.keyboard.press('ArrowLeft')
  assert.equal(await line.getAttribute('aria-valuetext'), '21 October. He is testing it with three gyms.')
  assert.deepEqual([await line.getAttribute('aria-valuenow'), await line.getAttribute('aria-valuemax')], ['7', '8'])
  await page.keyboard.press('Home')
  await page.keyboard.press('ArrowLeft')
  assert.equal(await line.getAttribute('aria-valuenow'), '1')
  await page.keyboard.press('ArrowDown')
  assert.equal(await page.evaluate(() => document.activeElement.getAttribute('aria-label')), 'Ada Ferri in your notes')
  await close()
})

await check('opens the person and the sentence; an open note follows the line until it is closed', async () => {
  const { page, asked, close } = await open({ width: 900, size: 14, beside: true })
  await page.locator('.name').first().click()
  await page.locator('.said').first().click()
  await page.waitForSelector('.person.open')
  await page.locator('.line').first().focus()
  await page.keyboard.press('ArrowLeft')
  await page.evaluate(() => dispatchEvent(new Event('kore-close')))
  assert.equal(await page.locator('.person.open').count(), 0)
  await page.keyboard.press('ArrowLeft')
  assert.deepEqual((await asked('open')).map(({ id, at, follow }) => [id, at, follow]),
    [['People/Leo Conti.md', 0, false], ['Meetings/Call with Leo 34.md', 34, false], ['Meetings/Call with Leo 62.md', 62, true]])
  await close()
})

await check('a changed note updates the page and leaves lines and focus where they were', async () => {
  const { page, close } = await open()
  await page.locator('.line').first().focus()
  await page.keyboard.press('ArrowLeft')
  await page.evaluate(() => { window.fake.items = window.fake.items.filter((p) => p.note.title !== 'Tom Weber'); dispatchEvent(new Event('kore-change')) })
  await page.waitForFunction(() => document.querySelectorAll('.person').length === 4)
  assert.equal(await said(page), 'He is testing it with three gyms.')
  assert.equal(await page.evaluate(() => document.activeElement.getAttribute('aria-label')), 'Leo Conti in your notes')
  await close()
})

await check('a finger scrolls up and down, and reads sideways', async () => {
  const { page, close } = await open({ touch: true, height: 500 })
  const box = await page.locator('.line').nth(1).boundingBox(), client = await page.context().newCDPSession(page)
  const touch = (type, x, y) => client.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] })
  const x = box.x + box.width - 60, y = box.y + box.height / 2
  await touch('touchStart', x, y)
  for (let i = 1; i <= 10; i++) await touch('touchMove', x - i * 24, y)
  assert.equal(await page.locator('.line.live').count(), 1)
  await touch('touchEnd')
  assert.notEqual(await said(page, 1), people[0].mentions.at(-1).text)
  const before = await page.evaluate(() => scrollY), sentence = await said(page, 1)
  await touch('touchStart', x, y)
  for (let i = 1; i <= 10; i++) await touch('touchMove', x, y - i * 12)
  await touch('touchEnd')
  assert.ok((await page.evaluate(() => scrollY)) > before + 40, 'the page scrolls')
  assert.equal(await said(page, 1), sentence)
  await close()
})

await check('nothing leaves the screen, from the smallest iPhone to the largest text', async () => {
  for (const options of [{ width: 320 }, { size: 28 }, { size: 40 }, { size: 53 }, { width: 520, size: 14 }]) {
    const { page, close } = await open(options)
    assert.deepEqual(await page.evaluate(() => [...document.querySelectorAll('h1, .name, .quiet, .axis span, .said')]
      .filter((e) => { const box = e.getBoundingClientRect(); return box.width && (box.left < 0 || box.right > innerWidth || (e.matches('.name') && box.width < 60)) }).map((e) => e.textContent)), [], JSON.stringify(options))
    await close()
  }
})

if (shots) {
  const made = { 'iphone-light': {}, 'iphone-dark': { theme: dark }, 'iphone-largest': { size: 40, height: 1800 }, 'iphone-small': { width: 320 }, 'mac-light': { width: 900, height: 620, size: 14 }, 'mac-dark': { width: 900, height: 620, size: 14, theme: dark }, 'mac-split': { width: 520, height: 620, size: 14 }, empty: { items: [] } }
  for (const [name, options] of Object.entries(made)) {
    const { page, close } = await open(options)
    await page.screenshot({ path: join(shots, name + '.png') })
    await close()
  }
}
await browser.close()
server.close()
if (failures) process.exit(1)

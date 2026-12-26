// The example page of the guide agents write pages by (skills/kore-pages/
// SKILL.md): it is copied, so it has to stand in every state.
//
//   node live-page-example.mjs [folder for screenshots]
import assert from 'node:assert/strict'
import { join } from 'node:path'
import { check, dark, day, finish, open as openPage, read } from './live-page-browser.mjs'

const shots = process.argv[2]
const html = read('../../../skills/kore-pages/SKILL.md').match(
  /```html\n(<!doctype html>[\s\S]*?)```/,
)[1]

/** Named so many weeks ago, once for each number. */
const project = (title, weeks) => ({
  note: { id: `Projects/${title}.md`, title, properties: {} },
  mentions: weeks.map((ago) => ({
    day: day(ago * 7 + 1),
    note: `daily/${day(ago * 7 + 1)}.md`,
    title: '',
    daily: true,
    place: 'sentence',
    text: 'x',
    at: 0,
  })),
})
const task = (title, text) => ({ note: `Projects/${title}.md`, title, text, done: false, at: 0 })
const items = {
  mentions: [
    project('Onboarding', [25, 24, 22, 20, 19, 17, 14, 12, 9]),
    project('New website', [23, 20, 19, 16, 12, 9, 8, 7, 6, 5, 4, 3]),
    project('In full swing', [6, 3, 1, 0]),
    project('Booking flow', [22, 18, 17, 13, 11, 9, 8, 6, 5]),
  ],
  tasks: [
    task('Booking flow', 'Tell Leo the yearly price'),
    task('Booking flow', 'Ask about the new gyms'),
    task('New website', 'Send Ada the plan for January'),
  ],
}
const open = (options = {}) => openPage(html, { items, ...options })

await check('shows what is quiet, its next task, and says so on its card', async () => {
  const { page, errors, asked, close } = await open()
  assert.deepEqual(await page.locator('.row strong').allTextContents(), [
    'New website',
    'Booking flow',
    'Onboarding',
  ])
  assert.deepEqual(await page.locator('.quiet').allTextContents(), [
    '3 weeks',
    '5 weeks',
    '9 weeks',
  ])
  assert.deepEqual(await page.locator('.next').allTextContents(), [
    'Next: Send Ada the plan for January',
    'Next: Tell Leo the yearly price',
    '',
  ])
  assert.equal(
    await page.locator('#status').textContent(),
    '3 projects quiet for three weeks or more.',
  )
  const [summary] = await asked('summary')
  assert.equal(summary.text, '3 projects')
  assert.deepEqual(
    summary.rows.map(({ title, bars }) => [title, bars.length]),
    [
      ['New website', 26],
      ['Booking flow', 26],
      ['Onboarding', 26],
    ],
  )
  await page.locator('.row').nth(1).click()
  assert.deepEqual(
    (await asked('open')).map(({ id }) => id),
    ['Projects/Booking flow.md'],
  )
  assert.deepEqual(errors, [])
  await close()
})

await check('has a line for an empty vault, for one still read, and for another app', async () => {
  const none = await open({ items: [] })
  assert.equal(
    await none.page.locator('#status').textContent(),
    'You are up to date with every project.',
  )
  await none.close()
  const reading = await open({ items: [], reading: true })
  assert.equal(await reading.page.locator('#status').textContent(), 'Still reading your notes.')
  await reading.page.goto(reading.page.url() + '?plain')
  assert.equal(
    await reading.page.locator('#status').textContent(),
    'This page reads your notes. Open it in Kore to see it.',
  )
  await reading.close()
})

await check(
  'fits the smallest iPhone and the largest text, with rows a thumb can hit',
  async () => {
    for (const options of [{}, { width: 320 }, { size: 40 }, { width: 640 }]) {
      const { page, close } = await open(options)
      assert.deepEqual(
        await page.evaluate(() => [
          document.documentElement.scrollWidth - innerWidth,
          Math.min(...[...document.querySelectorAll('.row')].map((row) => row.offsetHeight)) >= 44,
        ]),
        [0, true],
        JSON.stringify(options),
      )
      await close()
    }
  },
)

if (shots) {
  for (const [name, options] of Object.entries({
    'example-iphone-light': {},
    'example-iphone-dark': { theme: dark },
    'example-mac-light': { width: 760, height: 520, size: 14 },
    'example-iphone-largest': { size: 40 },
  })) {
    const { page, close } = await open(options)
    await page.screenshot({ path: join(shots, name + '.png') })
    await close()
  }
}
await finish()

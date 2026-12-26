// A page that acts, written as the guide says (skills/kore-pages/SKILL.md):
// the flows of both apps press its buttons for real; here is how it draws.
//
//   node live-page-acting.mjs [folder for screenshots]
import assert from 'node:assert/strict'
import { join } from 'node:path'
import { check, dark, finish, open as openPage, read } from './live-page-browser.mjs'

const shots = process.argv[2]
const html = read('live-page-acting.html')
const project = (title, status = 'Active', acted = false) => ({
  id: `Projects/${title}.md`,
  title,
  properties: { status },
  acted,
})
const task = (title, text, done = false) => ({
  id: `${title} ${text}`,
  note: `Projects/${title}.md`,
  title,
  text,
  done,
  at: 0,
  acted: done,
})
const items = {
  notes: [
    project('Booking flow'),
    project('Garden', 'Paused'),
    project('Onboarding', 'Paused', true),
  ],
  tasks: [
    task('Booking flow', 'Ask about the new gyms'),
    task('Booking flow', 'Tell Leo the yearly price', true),
    task('Garden', 'Water it'),
    task('Onboarding', 'Write the proposal'),
  ],
}

await check('only reads until the person lets it act', async () => {
  const { page, close } = await openPage(html, { items })
  assert.equal(await page.locator('.tick, button.value').count(), 0)
  assert.deepEqual(await page.locator('.name').allTextContents(), ['Booking flow', 'Onboarding'])
  await page.evaluate(() => {
    kore.acts = true
    dispatchEvent(new Event('kore-change'))
  })
  await page.locator('.tick').first().waitFor()
  await close()
})

await check('says which task and which property was pressed, and draws again', async () => {
  const { page, errors, asked, close } = await openPage(html, { items, acts: true })
  const before = (await asked('notes')).length
  await page.getByRole('checkbox', { name: 'Tell Leo' }).click()
  await page.getByRole('button', { name: 'Status of Onboarding: Paused' }).click()
  assert.deepEqual(
    [await asked('tick'), await asked('choose')],
    [
      [{ ask: 'tick', task: 'Booking flow Tell Leo the yearly price', done: false }],
      [{ ask: 'choose', note: 'Projects/Onboarding.md', property: 'status' }],
    ],
  )
  await page.waitForFunction(
    (before) =>
      window.fake.asked.filter((question) => question.ask === 'notes').length === before + 2,
    before,
  )
  assert.deepEqual(errors, [])
  await close()
})

await check(
  'fits the smallest iPhone and the largest text, with buttons a thumb can hit',
  async () => {
    for (const options of [{}, { width: 320 }, { size: 40 }]) {
      const { page, close } = await openPage(html, { items, acts: true, ...options })
      assert.deepEqual(
        await page.evaluate(() => [
          document.documentElement.scrollWidth - innerWidth,
          [...document.querySelectorAll('button')].every((button) => button.offsetHeight >= 44),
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
    'acting-light': {},
    'acting-dark': { theme: dark },
  })) {
    const { page, close } = await openPage(html, { items, acts: true, ...options })
    await page.screenshot({ path: join(shots, name + '.png') })
    await close()
  }
}
await finish()

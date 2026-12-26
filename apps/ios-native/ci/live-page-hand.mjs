// The script that tells Kore of a real press (LivePageFrame.hand), in a
// browser: one press begins once, whatever clicks the browser adds.
//
//   node live-page-hand.mjs
import assert from 'node:assert/strict'
import { check, finish, open as openPage, read } from './live-page-browser.mjs'

const hand = read('../KoreNative/LivePages/LivePageFrame.swift').match(
  /static let hand = """\n([\s\S]*?)"""/,
)[1]
const html = `<!doctype html><html><head></head><body><p id="by">.</p><button>Tick</button>
  <label for="far">Far</label><input type="checkbox" id="far"><label id="near">Near <input type="checkbox"></label></body></html>`
const { page, close } = await openPage(html)
await page.evaluate((hand) => {
  window.felt = []
  webkit.messageHandlers.hand = { postMessage: (message) => felt.push(message) }
  ;(0, eval)(hand)
}, hand)

async function begun(press) {
  await page.evaluate(() => {
    felt.length = 0
  })
  await press()
  return page.evaluate(() => felt.filter((message) => message.begins).length)
}

for (const [name, wanted, press] of [
  ['a click', 1, () => page.click('button')],
  [
    'two clicks',
    2,
    async () => {
      await page.click('button')
      await page.click('button')
    },
  ],
  ['a click on a label', 1, () => page.click('label[for]')],
  ['a click on a label around its box', 1, () => page.click('#near', { position: { x: 3, y: 5 } })],
  [
    'a key',
    1,
    async () => {
      await page.focus('button')
      await page.keyboard.press('Enter')
    },
  ],
  ['the space bar', 1, () => page.keyboard.press('Space')],
  [
    'a held key',
    1,
    async () => {
      for (let repeat = 0; repeat < 4; repeat++) await page.keyboard.down('Enter')
      await page.keyboard.up('Enter')
    },
  ],
  [
    "the page's own click",
    0,
    () =>
      page.evaluate(() => {
        document.querySelector('button').click()
        document.querySelector('label').click()
      }),
  ],
])
  await check(`${name} begins ${wanted}`, async () => assert.equal(await begun(press), wanted))

await close()
await finish()

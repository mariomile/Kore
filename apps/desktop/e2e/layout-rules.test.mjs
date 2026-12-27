import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { after, before, test } from 'node:test'
import { chromium } from 'playwright'
import { findLayoutProblems } from './layout-rules.mjs'

const prebaked = '/opt/pw-browsers/chromium'
let browser
let page
before(async () => {
  browser = await chromium.launch(existsSync(prebaked) ? { executablePath: prebaked } : {})
  page = await browser.newPage({ viewport: { width: 400, height: 300 } })
})
after(() => browser?.close())

/** The rules a page made of `body` breaks. */
async function broken(body, touch = false) {
  await page.setContent(`<body style="margin: 20px; font: 14px sans-serif">${body}</body>`)
  return (await page.evaluate(findLayoutProblems, { touch })).map(({ rule }) => rule)
}

test('a page with room for all of it breaks no rule', async () => {
  assert.deepEqual(
    await broken('<button style="width: 60px; height: 48px">New</button><p>Words</p>', true),
    [],
  )
})

test('a page wider than its window', async () => {
  assert.deepEqual(await broken('<div style="width: 900px">Wide</div>'), [
    'page wider than its window',
  ])
})

test('a button under a strip that takes its clicks', async () => {
  const strip = '<div style="position: fixed; inset: 0 0 auto; height: 80px"></div>'
  assert.deepEqual(await broken(`<button>Tab</button>${strip}`), [
    'control covered by something else',
  ])
  assert.deepEqual(
    await broken(`<button>Tab</button>${strip.replace('height', 'pointer-events: none; height')}`),
    [],
  )
})

test('an icon button nobody named', async () => {
  assert.deepEqual(await broken('<button><svg width="16" height="16"></svg></button>'), [
    'control without a name',
  ])
  assert.deepEqual(
    await broken('<button aria-label="More"><svg width="16" height="16"></svg></button>'),
    [],
  )
})

test('a target too small for a finger, unless something round it takes the tap for it', async () => {
  const button = (style) =>
    `<style>b { position: absolute; inset: -6px }</style><button style="position: relative; width: 36px; height: 36px; padding: 0">A${style}</button>`
  assert.deepEqual(await broken(button(''), true), ['touch target under 44 points'])
  assert.deepEqual(await broken(button('<b></b>'), true), [])
  assert.deepEqual(await broken(button('')), [])
})

test('words cut at the side, unless they end in an ellipsis', async () => {
  const box = (style) =>
    `<div style="width: 60px; overflow: hidden; white-space: nowrap; ${style}">Longer than its box</div>`
  assert.deepEqual(await broken(box('')), ['words cut at the side'])
  assert.deepEqual(await broken(box('text-overflow: ellipsis')), [])
})

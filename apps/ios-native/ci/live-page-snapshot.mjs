// What leaves with a page that is shared (KoreNative/Web/live-page-snapshot.js),
// in a browser: what is drawn, and not a word more.
//
//   node live-page-snapshot.mjs [folder for screenshots]
import assert from 'node:assert/strict'
import { join } from 'node:path'

import {
  check,
  dark,
  day,
  differing,
  finish,
  light,
  open as openPage,
  read,
  show,
} from './live-page-browser.mjs'

const shots = process.argv[2]
const script = read('../KoreNative/Web/live-page-snapshot.js')
const LINE = 'Snapshot from Kore, December 26, 2026 at 20:30'
const people = read('../../../skills/kore-pages/people.html')
const acting = read('./live-page-acting.html')

const colors = (theme, scheme) =>
  `color-scheme:${scheme};` +
  Object.entries({ ...theme, size: '17px', font: 'Inter, sans-serif', top: '0px' })
    .map(([name, value]) => `--kore-${name}:${value};`)
    .join('')
const take = async (page, isDark = false) => {
  const given = {
    title: 'A <page>',
    line: LINE,
    light: colors(light, 'light'),
    dark: colors(dark, 'dark'),
    isDark,
  }
  const file = await page.evaluate(
    ([script, given]) => new Function(...Object.keys(given), script)(...Object.values(given)),
    [script, given],
  )
  const [, root, head, body] = file.web.match(
    /^<!doctype html>\n<html([^>]*)>(<head>.*<\/head>)(<body.*<\/body>)<\/html>$/s,
  )
  return { ...file, root, head, body }
}
/** A page of these words and this style, taken. */
async function taken(body, style = '', options = {}) {
  const html = `<!doctype html><html><head><style>${style}</style></head><body>${body}<p id="by"></p></body></html>`
  const { page, close } = await openPage(html, options)
  const found = await take(page)
  await close()
  return found
}

const long =
  'It begins like any other sentence and then goes on for so long that nobody sees the word heliotrope at its end.'
const mention = (ago, text) => ({
  day: day(ago),
  note: `Calls/Secret folder ${ago}.md`,
  title: 'Call',
  daily: false,
  place: 'sentence',
  text,
  at: 0,
})
const ada = {
  note: { id: 'People/Ada Ferri.md', title: 'Ada Ferri', properties: { role: 'Designer' } },
  mentions: [
    mention(120, 'An earlier thing she said.'),
    mention(110, 'A second thing.'),
    mention(100, 'A third thing.'),
    mention(60, `Ada is going freelance. ${long} ${long}`),
  ],
}

const desk = ['Booking flow', 'New website'].map((title) => ({
  id: `Projects/${title}.md`,
  title,
  properties: { status: 'Active' },
  acted: false,
}))
const tasks = desk.map(({ id, title }) => ({
  id: `${id}#1`,
  note: id,
  title,
  text: `Tell Leo about ${title}`,
  done: false,
  at: 0,
  acted: false,
}))

await check('a page of people: its words as drawn, no path, no script, no mark', async () => {
  const { page, close } = await openPage(people, { items: [ada] })
  const before = await page.evaluate(() => document.documentElement.outerHTML)
  const { body, web, sheet } = await take(page)
  assert.equal(
    await page.evaluate(() => document.documentElement.outerHTML),
    before,
    'the page is not touched',
  )
  assert.match(body, /Ada Ferri/)
  assert.match(body, /Ada is going freelance\. It begins/)
  assert.doesNotMatch(body, /heliotrope/, 'what the page cuts is cut')
  assert.match(body, /…</)
  assert.doesNotMatch(body, /earlier thing|second thing/, 'nor what a sweep would show')
  assert.doesNotMatch(web + sheet, /\.md|kore:page|<script|<template|aria-|data-id/)
  assert.ok(body.includes(LINE))
  await close()
})

await check('what is closed, hidden or see-through is not in the file', async () => {
  const { body } = await taken(
    `<details><summary>More</summary><p>closedwords</p></details><details open><summary>Open</summary><p>openwords</p></details>
     <p style="display:none">gonewords</p><p style="visibility:hidden">hiddenwords</p><p style="opacity:0">clearwords</p>
     <div style="height:0;overflow:hidden"><p>foldedwords</p></div>
     <p style="position:absolute;left:-9999px">farwords</p><p hidden>atthewords</p><!-- commentwords -->
     <p title="titlewords" data-note="datawords" aria-label="spokenwords">Seen</p>
     <input type="hidden" value="fieldwords"><select><option>One<option selected>Two<option>otherwords</select>
     <img alt="altwords" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=">`,
  )
  assert.doesNotMatch(
    body,
    /closedwords|gonewords|hiddenwords|clearwords|foldedwords|farwords|atthewords|commentwords|titlewords|datawords|spokenwords|fieldwords|otherwords|altwords/,
  )
  for (const word of ['More', 'openwords', 'Seen', 'Two']) assert.ok(body.includes(word), word)
})

await check('what lies below the screen, or scrolls in a box, is there', async () => {
  const { body } = await taken(
    `<div style="height:3000px">Top</div><p>belowwords</p><div style="height:100px;overflow:auto"><p style="height:400px">In a box</p><p>scrolledwords</p></div>`,
  )
  for (const word of ['belowwords', 'scrolledwords']) assert.ok(body.includes(word), word)
  assert.match(body, /data-long/)
})

await check('a page that is one screen with a list in it is as long as its list', async () => {
  const { body } = await taken(
    `<div class="app"><header>Head</header><main>${'<p>Row</p>'.repeat(80)}<p>lastrow</p></main></div>`,
    'body{margin:0;padding:0;height:100vh;overflow:hidden}.app{height:100vh;display:flex;flex-direction:column;overflow:hidden}main{flex:1;overflow:auto;min-height:0}',
  )
  assert.ok(body.includes('lastrow'))
  assert.equal(body.match(/data-long/g).length, 2)
})

await check('what the style draws from an attribute comes along, a note’s path never', async () => {
  const { body } = await taken(
    `<p data-tag="Late" data-note="People/Ada.md" class="tag unheard">One</p>`,
    '.tag::after{content:attr(data-tag)}[data-note]{color:red}',
  )
  assert.match(body, /data-tag="Late"/)
  assert.doesNotMatch(body, /Ada|unheard/)
})

await check('links lead nowhere and look the same, ticks and fields stay as they are', async () => {
  const { body } = await taken(
    `<a href="https://example.com/secret">A link</a><button onclick="go()">Press</button><input type="checkbox"><input id="name">
     <script>document.querySelector('input').checked = true; document.querySelector('#name').value = 'typedwords'</script>`,
  )
  assert.doesNotMatch(body, /href|example|onclick/)
  assert.match(body, /underline/)
  assert.match(body, /type="checkbox"[^>]*checked/)
  assert.match(body, /value="typedwords"/)
})

await check('drawings stay: a chart with its words, an icon from a store, a canvas', async () => {
  const { body } = await taken(
    `<svg style="display:none"><symbol id="i" viewBox="0 0 9 9"><title>secret</title><path d="M0 0h9"/></symbol></svg>
     <svg width="100" height="50"><title>secret</title><use href="#i"/><text x="2" y="20">Axis</text><text x="2" y="900">secret</text></svg>
     <canvas width="10" height="10"></canvas>`,
  )
  assert.match(body, /<symbol id="i"/)
  assert.match(body, /<use href="#i"/)
  assert.match(body, /Axis/)
  assert.match(body, /<img[^>]+src="data:image\/png/)
  assert.doesNotMatch(body, /secret/)
})

await check('nothing in the page’s words or style ends its part of the file', async () => {
  const { body, head } = await taken(
    `<p id="x"></p><script>document.querySelector('#x').textContent = '</body><script>alert(1)<\\/script>'</script>`,
    `p::after{content:"\\3c/style>\\3cscript>"}`,
  )
  assert.match(body, /&lt;\/body&gt;&lt;script&gt;/)
  assert.equal(head.match(/<\/style/g).length, 1)
  assert.match(head, /<title>A &lt;page&gt;<\/title>/)
})

/** The page as it is, and its file on the same screen: the height of the page and how many of its pixels moved. */
await check('the file looks like the page, in light and in dark', async () => {
  for (const theme of [light, dark]) {
    for (const [name, html, options] of [
      [
        'people',
        people,
        {
          items: [ada, { ...ada, note: { ...ada.note, id: 'People/Leo.md', title: 'Leo Conti' } }],
        },
      ],
      ['people-wide', people, { items: [ada], width: 900, height: 620 }],
      ['desk', acting, { items: { notes: desk, tasks }, acts: true }],
    ]) {
      const { page, close } = await openPage(html, { theme, ...options })
      const file = await take(page, theme === dark)
      const live = await page.screenshot()
      await close()
      for (const kind of ['web', 'sheet']) {
        const { page: reader, close } = await show(
          file[kind].replace('<kore-line', '<kore-line style="visibility:hidden"'),
          { theme, ...options },
        )
        const still = await reader.screenshot()
        if (shots && kind === 'web') {
          await reader.setContent(file.web)
          await reader.screenshot({
            path: join(shots, `${name}-${theme === dark ? 'dark' : 'light'}.png`),
          })
        }
        const moved = await differing(live, still)
        assert.ok(moved < 0.004, `${name} ${kind}: ${(moved * 100).toFixed(2)}% of it moved`)
        await close()
      }
    }
  }
})
await finish()

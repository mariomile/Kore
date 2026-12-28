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
  assert.doesNotMatch(web + sheet, /\.md|kore:page|<script|aria-|data-id/)
  assert.doesNotMatch(web + sheet, /<template[^>]*>[^<]/, 'nothing in a place kept')
  assert.ok(web.includes(LINE) && sheet.includes(LINE))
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
  assert.equal(body.match(/data-long="y"/g).length, 3)
})

await check(
  'a cut around a box that could scroll still cuts, and a drawer off the screen is not there',
  async () => {
    const { body } = await taken(
      `<div style="max-height:40px;overflow:hidden"><div style="overflow-x:auto"><table><tr><td>Firstrow<tr><td>Second<tr><td>Third<tr><td>cutwords</table></div></div>
     <aside style="position:fixed;left:0;right:0;bottom:0;transform:translateY(100%)"><p>drawerwords</p></aside>
     <aside style="position:fixed;top:0;left:-400px;width:300px"><p>sidewords</p></aside>
     <p style="clip-path:inset(100%)">clippedwords</p><p style="color:transparent">paintlesswords</p><p style="filter:opacity(0)">filteredwords</p>
     <details><summary>S</summary>loosewords</details><div hidden="until-found">foundwords</div>
     <input style="width:60px" value="A long field whose end fieldwords is out of sight">`,
    )
    assert.ok(body.includes('Firstrow'))
    assert.doesNotMatch(
      body,
      /cutwords|drawerwords|sidewords|clippedwords|paintlesswords|filteredwords|loosewords|foundwords|fieldwords/,
    )
  },
)

await check('no name a page gives, of a note or of anything, is in the file', async () => {
  const { body, web } = await taken(
    `<p class="t" data-tip="Full sentence tipwords">Short</p><p data-state="open" data-folder="People/Secret">Told apart</p>
     <svg width="100" height="50"><defs><clipPath id="People/One.md"><rect width="9" height="9"/><!-- commentwords --></clipPath></defs>
     <g id="People/Two.md" clip-path="url(#People/One.md)"><rect width="9" height="9"/></g></svg><div style="--note:'People/Three.md'">a</div>`,
    '.t:hover::after{content:attr(data-tip)}[data-state=open],[data-folder]{color:red}',
  )
  assert.doesNotMatch(web, /tipwords|People|commentwords/)
  assert.match(body, /data-state="open" data-folder=""/)
  const [, id] = body.match(/<clipPath id="(k\d+)"/)
  assert.ok(body.includes(`clip-path="url(#${id})"`))
})

await check(
  'Kore’s line is under the page and in reach, and nothing moves or is counted for it',
  async () => {
    const rows = '<p>Row</p>'.repeat(60)
    for (const [name, body, style] of [
      [
        'shell',
        `<div class="app"><header>Head</header><main>${rows}</main></div>`,
        'html,body{height:100%;margin:0;padding:0;overflow:hidden}.app{height:100%;display:flex;flex-direction:column}main{flex:1;overflow:auto;min-height:0}',
      ],
      ['side by side', `<nav>Side</nav><main>${rows}</main>`, 'body{display:flex;gap:20px}'],
      [
        'a column',
        `<main>${rows}</main>`,
        'main{max-width:300px;margin:0 auto;padding:0 10px 40px}main p{border-bottom:3px solid red}main p:last-child{border:0}',
      ],
      [
        'rows',
        `<ul><li>a<li hidden>b<li>c<li>d</ul>`,
        'li:nth-child(odd){background:#fdd}[hidden]{display:none}',
      ],
    ]) {
      const file = await taken(body, style)
      for (const kind of ['web', 'sheet']) {
        const { page, close } = await show(file[kind])
        const found = await page.evaluate(() => {
          const root = document.documentElement
          root.scrollTop = 1e6
          const line = getComputedStyle(root, '::after')
          const last = [...document.body.querySelectorAll('main,ul,p,li')].reduce(
            (most, part) => Math.max(most, part.getBoundingClientRect().bottom),
            0,
          )
          const scroller = document.querySelector('main')
          return {
            room: Math.round(
              innerHeight -
                Math.min(last, document.body.getBoundingClientRect().bottom + 1e6 * !scroller),
            ),
            line: parseFloat(line.height),
            length: root.scrollHeight,
            inside: scroller ? scroller.scrollHeight : 0,
            border: getComputedStyle(document.querySelector('p:last-child') ?? root)
              .borderBottomWidth,
            zebra: [...document.querySelectorAll('li')]
              .filter((row) => row.textContent)
              .map((row) => getComputedStyle(row).backgroundColor !== 'rgba(0, 0, 0, 0)')
              .join(),
          }
        })
        assert.ok(found.line > 10, `${name} ${kind}: no line, ${JSON.stringify(found)}`)
        if (kind === 'sheet' && found.inside)
          assert.ok(found.length > found.inside, `${name}: ${JSON.stringify(found)}`)
        if (name === 'a column') assert.equal(found.border, '0px')
        if (name === 'rows') assert.equal(found.zebra, 'true,true,false')
        if (shots) await page.screenshot({ path: join(shots, `${name}-${kind}.png`) })
        await close()
      }
    }
  },
)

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
  const [, id] = body.match(/<symbol id="(k\d+)"/)
  assert.ok(body.includes(`<use href="#${id}"`))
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

await check('words in any colour that can be seen are in the file', async () => {
  const seen = [
    '#000',
    'red',
    'rgb(9 9 0 / 50%)',
    'color(srgb 1 0 0)',
    'oklch(60% 0.2 0)',
    'hsl(0 0% 0%)',
    'lab(40 20 0)',
  ]
  const unseen = [
    'transparent',
    'rgb(9 9 9 / 0)',
    'rgba(0,0,0,0)',
    'color(srgb 1 0 0 / 0)',
    'oklch(60% 0.2 20 / 0%)',
    'lab(40 20 9 / 0)',
  ]
  const row = (word) => (color, at) => `<p style="color:${color}">${word}${at}.</p>`
  const { body } = await taken(seen.map(row('seen')).join('') + unseen.map(row('gone')).join(''))
  for (const [at, color] of seen.entries()) assert.ok(body.includes(`seen${at}.`), color)
  for (const [at, color] of unseen.entries()) assert.ok(!body.includes(`gone${at}.`), color)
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
          file[kind].replace('</style>', ':root:root::after{visibility:hidden}</style>'),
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

// Temporary probe: what makes moving focus into and out of a long note slow in
// WebKit. Times editor.focus() and a sidebar button's focus() (median of 7), first
// with the full stylesheet, then with groups of rules removed, one group per run.
// Usage: BASE=... [ENGINE=webkit] [ONLY=group,group] node focus-bisect.mjs
import { chromium, webkit, openVault, settled } from './lib.mjs'
const engine = process.env.ENGINE === 'chromium' ? chromium : webkit
const GROUPS = {
  groupFocusWithin: [[':where(.group', ':focus-within']],
  groupFocusVisible: [[':where(.group', ':focus-visible']],
  groupAny: [[':where(.group']],
  otherFocusWithin: [[':focus-within', '!:where(.group']],
  baseline: [],
  focusWithin: [':focus-within'],
  focusVisible: [':focus-visible'],
  focus: [':focus'],
  has: [':has('],
  pmFocused: ['ProseMirror-focused'],
  hover: [':hover'],
  active: [':active'],
  allPseudo: [':focus', ':has(', ':hover', ':active', 'ProseMirror-focused'],
}
const only = (process.env.ONLY ?? Object.keys(GROUPS).join(',')).split(',')
const LONG = process.env.NOTE ?? 'Input/Readwise/Books/The Long Import.md'

const browser = await engine.launch()
for (const group of only) {
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: 'no-preference' })
  await context.addInitScript(() => {
    const getItem = Storage.prototype.getItem
    Storage.prototype.getItem = function (key) {
      return String(key).startsWith('kore.vault-compat.offered:') ? '1' : getItem.call(this, key)
    }
  })
  const page = await context.newPage()
  page.setDefaultTimeout(60000)
  await openVault(page)
  await page.evaluate((p) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`), LONG)
  await settled(page, 800)
  await page.waitForTimeout(1500)
  const removed = await page.evaluate((tokens) => {
    let count = 0
    const walk = (list, owner) => {
      for (let i = list.length - 1; i >= 0; i--) {
        const rule = list[i]
        if (rule.cssRules && !(rule instanceof CSSStyleRule)) walk(rule.cssRules, rule)
        else if (rule instanceof CSSStyleRule && tokens.some((t) => (Array.isArray(t) ? t : [t]).every((part) => (part.startsWith('!') ? !rule.selectorText.includes(part.slice(1)) : rule.selectorText.includes(part))))) {
          owner.deleteRule(i)
          count++
        }
      }
    }
    for (const sheet of document.styleSheets) {
      try {
        walk(sheet.cssRules, sheet)
      } catch {}
    }
    return count
  }, GROUPS[group])
  await page.waitForTimeout(800)
  const result = await page.evaluate(async () => {
    const editor = document.querySelector('.kore-swipe-page:not([inert]) .ProseMirror')
    const outside = document.querySelector('#workspace-sidebar button')
    const nodes = editor.querySelectorAll('*').length
    const wait = (ms) => new Promise((r) => setTimeout(r, ms))
    const intoNote = []
    const outOfNote = []
    const intoNoPrevent = []
    for (let i = 0; i < 7; i++) {
      outside.focus({ preventScroll: true })
      await wait(120)
      document.documentElement.getBoundingClientRect()
      let t = performance.now()
      editor.focus({ preventScroll: true })
      intoNote.push(performance.now() - t)
      await wait(120)
      document.documentElement.getBoundingClientRect()
      t = performance.now()
      outside.focus({ preventScroll: true })
      outOfNote.push(performance.now() - t)
      await wait(120)
      document.documentElement.getBoundingClientRect()
      t = performance.now()
      editor.focus()
      intoNoPrevent.push(performance.now() - t)
      await wait(120)
    }
    const median = (xs) => +xs.sort((a, b) => a - b)[Math.floor(xs.length / 2)].toFixed(1)
    return { nodes, intoNote: median(intoNote), outOfNote: median(outOfNote), intoNoPrevent: median(intoNoPrevent) }
  })
  console.log(`${group.padEnd(13)} rules removed ${String(removed).padStart(4)} | focus into the note ${result.intoNote} ms, out of it ${result.outOfNote} ms, into without preventScroll ${result.intoNoPrevent} ms (${result.nodes} nodes)`)
  await context.close()
}
await browser.close()

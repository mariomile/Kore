// Which of the bare `*` rules is toxic in WebKit? Mac-like baseline (Tailwind's old-Safari fallback removed).
import { session } from './setup.mjs'
const REDUCED = process.env.REDUCED === '1'
const { browser, page, engine, tab } = await session({ reduced: REDUCED })
await tab(1).click()
await (await import('./lib.mjs')).settled(page)
await page.evaluate(() => {
  const main = [...document.styleSheets].find((s) => s.cssRules.length > 500)
  const holder = document.createElement('style'); document.head.appendChild(holder)
  const force = () => { const t = performance.now(); void document.body.offsetWidth; return performance.now() - t }
  const med = (xs) => +xs.sort((a, b) => a - b)[Math.floor(xs.length / 2)].toFixed(0)
  const surf = () => document.querySelector('.workspace-main[data-active] [data-page-surface]') ?? document.querySelector('[data-page-surface]')
  const probe = () => {
    force()
    const s = surf()
    const o = {}
    const a = []; for (let i = 0; i < 5; i++) { s.style.setProperty('--kore-probe3', String(Math.random())); a.push(force()) }
    o.surfaceVar = med(a)
    const warm = document.querySelector('.kore-warm-note')
    const b = []; for (let i = 0; i < 6; i++) { warm.toggleAttribute('inert'); b.push(force()) }
    o.warmInert = med(b)
    const show = [], hide = []
    for (let i = 0; i < 4; i++) { warm.classList.remove('kore-warm-note'); show.push(force()); warm.classList.add('kore-warm-note'); hide.push(force()) }
    o.warmShow = med(show); o.warmHide = med(hide)
    const active = s.querySelector('.kore-swipe-page')
    const c = []
    for (let i = 0; i < 4; i++) { const copy = active.cloneNode(true); active.parentNode.appendChild(copy); c.push(force()); copy.remove(); force() }
    o.cloneActivePage = med(c)
    o.activeEls = active.querySelectorAll('*').length; o.warmEls = warm.querySelectorAll('*').length
    return o
  }
  const flat = []
  const ser = (rules, drop, ctx) => {
    let out = ''
    for (const r of rules) {
      if (r instanceof CSSStyleRule) { if (drop(r, ctx)) continue; out += r.cssText + '\n' }
      else if (r.cssRules && !(r instanceof CSSKeyframesRule)) {
        const head = r.cssText.slice(0, r.cssText.indexOf('{'))
        if (drop(r, ctx)) continue
        out += `${head}{\n${ser(r.cssRules, drop, ctx + head.trim() + ' ')}}\n`
      } else out += r.cssText + '\n'
    }
    return out
  }
  const isBareStar = (r) => r instanceof CSSStyleRule && r.selectorText.split(',').some((s) => /^\*(::[a-z-]+)?$|^\*$/.test(s.trim()))
  window.__stars = () => { const out = []; ser(main.cssRules, (r, ctx) => { if (isBareStar(r)) out.push({ ctx, sel: r.selectorText, text: r.style.cssText.slice(0, 200), n: r.style.length }); return false }, ''); return out }
  window.__variant = (which) => {
    // which: { macLike, dropStarIndexes: number[] | 'all' | 'none', keepOnly?: number }
    let idx = -1
    const drop = (r) => {
      if (which.macLike && r instanceof CSSLayerBlockRule && r.name === 'properties') return true
      if (!isBareStar(r)) return false
      idx++
      if (which.drop === 'all') return true
      if (Array.isArray(which.drop)) return which.drop.includes(idx)
      if (typeof which.keepOnly === 'number') return idx !== which.keepOnly
      return false
    }
    holder.textContent = ser(main.cssRules, drop, '')
    main.disabled = true
    const res = probe()
    holder.textContent = ''
    main.disabled = false
    force()
    return res
  }
  window.__probe = probe
})
const stars = await page.evaluate(() => window.__stars())
console.log(`=== ${engine} reducedMotion=${REDUCED}`)
stars.forEach((s, i) => console.log(`  star#${i}: [${s.ctx.trim().slice(0, 60)}] ${s.sel}  { ${s.text.slice(0, 150)} } (${s.n} decls)`))
const show = (name, r) => console.log(name.padEnd(46), JSON.stringify(r))
show('live sheet', await page.evaluate(() => window.__probe()))
show('mac-like (no tw fallback)', await page.evaluate(() => window.__variant({ macLike: true })))
show('mac-like, ALL bare * rules dropped', await page.evaluate(() => window.__variant({ macLike: true, drop: 'all' })))
// star#0 is the tw fallback itself (already gone in mac-like); test the others one by one
for (let i = 1; i < stars.length; i++) show(`mac-like, drop star#${i}`, await page.evaluate((i) => window.__variant({ macLike: true, drop: [i] }), i))
for (let i = 1; i < stars.length; i++) show(`mac-like, keep ONLY star#${i}`, await page.evaluate((i) => window.__variant({ macLike: true, keepOnly: i }), i))
show('mac-like again', await page.evaluate(() => window.__variant({ macLike: true })))
await browser.close()

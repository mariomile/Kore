import { session } from './setup.mjs'
const { browser, page, engine } = await session({ reduced: false })
const out = await page.evaluate(() => {
  const force = () => { const t = performance.now(); void document.body.offsetWidth; return Math.round(performance.now() - t) }
  const o = {}
  o.rootVars = []
  for (let i = 0; i < 30; i++) { document.documentElement.style.setProperty('--kore-probe2', String(Math.random())); o.rootVars.push(force()) }
  // realistic probes
  const surf = document.querySelector('.workspace-main[data-active] [data-page-surface]') ?? document.querySelector('[data-page-surface]')
  o.surfaceEls = surf.querySelectorAll('*').length
  o.surfaceVisibility = []
  for (let i = 0; i < 10; i++) { surf.style.visibility = i % 2 ? '' : 'hidden'; o.surfaceVisibility.push(force()) }
  o.surfaceColor = []
  for (let i = 0; i < 10; i++) { surf.style.color = i % 2 ? '' : 'rgb(1,2,3)'; o.surfaceColor.push(force()) }
  o.surfaceVar = []
  for (let i = 0; i < 10; i++) { surf.style.setProperty('--kore-probe3', String(i)); o.surfaceVar.push(force()) }
  o.surfaceReinsert = []
  for (let i = 0; i < 6; i++) { const p = surf.parentNode, n = surf.nextSibling; surf.remove(); const a = force(); p.insertBefore(surf, n); o.surfaceReinsert.push(a, force()) }
  const warm = document.querySelector('.kore-warm-note')
  o.warmEls = warm?.querySelectorAll('*').length
  o.warmClass = []
  if (warm) for (let i = 0; i < 8; i++) { warm.classList.toggle('kore-warm-note'); o.warmClass.push(force()) }
  o.warmInert = []
  if (warm) for (let i = 0; i < 8; i++) { warm.toggleAttribute('inert'); o.warmInert.push(force()) }
  o.rootVarsAfter = []
  for (let i = 0; i < 6; i++) { document.documentElement.style.setProperty('--kore-probe2', String(Math.random())); o.rootVarsAfter.push(force()) }
  o.rootCustomProps = (() => { let n = 0; const cs = getComputedStyle(document.documentElement); for (let i = 0; i < cs.length; i++) if (cs[i].startsWith('--')) n++; return n })()
  return o
})
console.log(`=== ${engine}`); for (const [k, v] of Object.entries(out)) console.log(k.padEnd(20), JSON.stringify(v))
await browser.close()

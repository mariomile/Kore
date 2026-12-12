// Facts about the engine this probe runs on.
import { chromium, webkit, BASE } from './lib.mjs'
const ENGINE = process.env.ENGINE ?? 'webkit'
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const page = await browser.newPage()
await page.goto(BASE)
const facts = await page.evaluate(() => {
  const t = performance.now(); let x = 0
  for (let i = 0; i < 3e7; i++) x += Math.sqrt(i ^ (x & 7))
  const jsLoopMs = Math.round(performance.now() - t)
  return {
    ua: navigator.userAgent,
    marginTrim: CSS.supports('margin-trim: inline'),
    tailwindFallbackActive: CSS.supports('((-webkit-hyphens: none) and (not (margin-trim: inline))) or ((-moz-orient: inline) and (not (color:rgb(from red r g b))))'),
    viewTransitions: typeof document.startViewTransition,
    contentVisibility: CSS.supports('content-visibility: hidden'),
    jsLoopMs, dpr: devicePixelRatio, cores: navigator.hardwareConcurrency,
  }
})
console.log(`=== env ${ENGINE}`, JSON.stringify(facts, null, 1))
await browser.close()

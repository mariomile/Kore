// Temporary check: sidebar folder and tag counts reveal on hover and on focus,
// and no outer `.group` sits above those rows. Usage: BASE=... node row-reveal.mjs
import { webkit, chromium, openVault, settled } from './lib.mjs'
const engine = process.env.ENGINE === 'chromium' ? chromium : webkit
const browser = await engine.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: 'reduce' })
await context.addInitScript(() => {
  const getItem = Storage.prototype.getItem
  Storage.prototype.getItem = function (key) {
    return String(key).startsWith('kore.vault-compat.offered:') ? '1' : getItem.call(this, key)
  }
})
const page = await context.newPage()
page.setDefaultTimeout(60000)
await openVault(page)
await settled(page, 800)
const report = await page.evaluate(() => {
  const rows = [...document.querySelectorAll('[data-folder-path], [data-top-tag-key]')]
  const outerGroups = rows.filter((row) => row.parentElement?.closest('.group')).map((row) => row.parentElement.closest('.group').className.slice(0, 80))
  return { rows: rows.length, folders: document.querySelectorAll('[data-folder-path]').length, outerGroups: [...new Set(outerGroups)] }
})
console.log('rows', report)
for (const selector of ['[data-folder-path]', '[data-top-tag-key]']) {
  const row = page.locator(selector).first()
  if ((await row.count()) === 0) { console.log(selector, 'none rendered'); continue }
  const count = row.locator('button span.tabular-nums').first()
  const opacity = () => count.evaluate((el) => getComputedStyle(el).opacity)
  await page.mouse.move(5, 890)
  await page.waitForTimeout(200)
  const rest = await opacity()
  await row.hover()
  await page.waitForTimeout(250)
  const hovered = await opacity()
  await page.mouse.move(700, 450)
  await page.waitForTimeout(250)
  await row.locator('button').last().focus()
  await page.waitForTimeout(250)
  const focused = await opacity()
  await page.evaluate(() => document.activeElement?.blur())
  await page.waitForTimeout(250)
  const blurred = await opacity()
  console.log(selector, { rest, hovered, focused, blurred })
}
await browser.close()

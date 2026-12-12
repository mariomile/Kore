// Shared: open the seeded vault with daily + 4 note tabs, like a real session.
import { chromium, webkit, openVault, settled } from './lib.mjs'
export async function session({ engine = process.env.ENGINE ?? 'webkit', reduced = true, tabs = 4 } = {}) {
  const browser = await (engine === 'webkit' ? webkit : chromium).launch()
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: reduced ? 'reduce' : 'no-preference' })
  const page = await context.newPage()
  page.setDefaultTimeout(60000)
  await openVault(page)
  const btn = (name) => page.getByRole('button', { name, exact: true }).first()
  await btn('All notes').click(); await settled(page); await btn('Tasks').click(); await settled(page); await btn('Daily notes').click(); await settled(page)
  const notes = await page.evaluate((n) => window.__koreDev.query(`select path from notes where kind='note' and path like 'Knowledge/%' order by path limit ${n}`, []).map((r) => r.path), tabs)
  for (const p of notes) { await page.evaluate((path) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(path)}`), p); await settled(page) }
  const tab = (i) => page.locator(`[role="tab"][data-tab-key="note:${notes[i]}"]`).first()
  return { browser, context, page, btn, tab, notes, engine }
}

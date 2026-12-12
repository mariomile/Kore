import { chromium, webkit, openVault, measure, settled, median } from './lib.mjs'
const RATE = Number(process.env.RATE ?? 1)
const REDUCED = process.env.REDUCED === '1'
const ENGINE = process.env.ENGINE ?? 'chromium'
const browser = await (ENGINE === 'webkit' ? webkit : chromium).launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, reducedMotion: REDUCED ? 'reduce' : 'no-preference' })
const page = await context.newPage()
page.setDefaultTimeout(60000)
await openVault(page)
if (RATE > 1 && ENGINE === 'chromium') {
  const cdp = await context.newCDPSession(page)
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: RATE })
}
const MOD = ENGINE === 'webkit' ? 'Meta' : 'Control'
const results = []
const rec = (r) => { results.push(r); if (process.env.VERBOSE) console.log(JSON.stringify(r)) }
const btn = (name) => page.getByRole('button', { name, exact: true }).first()

// warm up lazy chunks once (first visit costs are reported separately)
rec(await measure(page, 'FIRST daily->allNotes', () => btn('All notes').click()))
rec(await measure(page, 'FIRST allNotes->tasks', () => btn('Tasks').click()))
await btn('Daily notes').click(); await settled(page)

for (let i = 0; i < 4; i++) {
  rec(await measure(page, 'daily->allNotes', () => btn('All notes').click()))
  rec(await measure(page, 'allNotes->tasks', () => btn('Tasks').click()))
  rec(await measure(page, 'tasks->daily', () => btn('Daily notes').click()))
}
for (let i = 0; i < 4; i++) {
  rec(await measure(page, 'daily->folder', () => page.getByText('Knowledge', { exact: true }).first().click()))
  rec(await measure(page, 'folder->daily', () => btn('Daily notes').click()))
}
// open notes by double-click in All notes (cold note each time), then Back
await btn('All notes').click(); await settled(page)
for (let i = 0; i < 6; i++) {
  const row = page.locator('[data-note-path]').nth(i + 3)
  rec(await measure(page, 'list->note (cold open)', () => row.dblclick()))
  rec(await measure(page, 'note->back to list', () => page.keyboard.press(`${MOD}+BracketLeft`)))
}
// forward into a note that is still warm
for (let i = 0; i < 4; i++) {
  rec(await measure(page, 'forward->note (warm)', () => page.keyboard.press(`${MOD}+BracketRight`)))
  rec(await measure(page, 'note->back to list', () => page.keyboard.press(`${MOD}+BracketLeft`)))
}
// tabs
const notes = await page.evaluate(() => window.__koreDev.query("select path from notes where kind='note' and path like 'Knowledge/%' order by path limit 6", []).map((r) => r.path))
for (const p of notes.slice(0, 5)) {
  rec(await measure(page, 'openLink note (new tab, cold)', () => page.evaluate((path) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(path)}`), p)))
}
for (let round = 0; round < 2; round++) {
  for (const p of notes.slice(0, 5).toReversed()) {
    const tab = page.locator(`[role="tab"][data-tab-key="note:${p}"]`).first()
    if (await tab.count()) rec(await measure(page, 'tab switch (warm note)', () => tab.click()))
  }
}
// wikilink click inside a note
const dailyTab = page.locator('[role="tab"][data-tab-key="surface:daily"]').first()
for (let i = 0; i < 4; i++) {
  await dailyTab.click(); await settled(page)
  const link = page.locator('.ProseMirror:visible .md-wikilink-view-label, .ProseMirror:visible [data-wikilink]').nth(i)
  if (await link.count()) rec(await measure(page, 'wikilink click (daily->note)', () => link.click()))
}
const by = {}
for (const r of results) (by[r.label] ??= []).push(r)
console.log(`\n=== ${ENGINE}  CPU ${RATE}x  reducedMotion=${REDUCED} noVT=${process.env.NOVT === '1'} base=${process.env.BASE ?? 'default'} ===`)
console.log('scenario'.padEnd(30), ' n', '| commit holdEnd ready finish | firstVisible fullyVisible | blocked maxGap vt')
for (const [label, rs] of Object.entries(by)) {
  const m = (f) => median(rs.map(f))
  const pad = (v, n) => String(v ?? '-').padStart(n)
  console.log(label.padEnd(30), pad(rs.length, 2), '|', pad(m((r) => r.vt?.commitDone ?? r.firstMut), 6), pad(m((r) => r.vt?.holdEnd), 7), pad(m((r) => r.vt?.ready), 5), pad(m((r) => r.vt?.finished), 6), '|',
    pad(m((r) => r.firstVisible), 12), pad(m((r) => r.fullyVisible), 12), '|', pad(m((r) => r.blocked), 7), pad(m((r) => r.maxFrameGap), 6), pad(rs.filter((r) => r.vt).length + '/' + rs.length, 5))
}
if (process.env.JSON_OUT) (await import('node:fs')).writeFileSync(process.env.JSON_OUT, JSON.stringify(results))
await browser.close()

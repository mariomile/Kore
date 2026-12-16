import { chromium } from 'playwright'
const b = await chromium.launch({ executablePath: '/opt/pw-browsers/chromium' })
const page = await b.newPage({ viewport: { width: 1300, height: 900 } })
page.on('pageerror', e => console.error('pageerror', String(e).slice(0, 200)))
await page.goto('http://localhost:1420/')
await page.waitForFunction(() => window.__koreDev && window.__koreDev.query('select count(*) c from notes',[])[0].c > 3, undefined, { timeout: 120000 })
const path = await page.evaluate(() => window.__koreDev.query("select path from notes where kind='note' order by path limit 1",[])[0].path)
console.log('note', path)
await page.evaluate(p => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`), path)
await page.waitForTimeout(2500)
const ed = page.locator('.ProseMirror:visible').first()
const cases = JSON.parse(process.argv[2])
for (const c of cases) {
  await ed.click()
  for (let i = 0; i < 3; i++) { await page.keyboard.press('Control+a'); await page.keyboard.press('Control+a'); await page.keyboard.press('Backspace') }
  await page.waitForTimeout(300)
  for (const step of c.steps) {
    if (step.t !== undefined) await page.keyboard.type(step.t, { delay: 30 })
    if (step.k) await page.keyboard.press(step.k)
    if (step.paste) await page.evaluate(({html, text}) => {
      const dt = new DataTransfer(); if (html) dt.setData('text/html', html); dt.setData('text/plain', text || '')
      document.activeElement.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
    }, step.paste)
    await page.waitForTimeout(60)
  }
  await page.waitForTimeout(1800)
  const md = await page.evaluate(p => window.__koreDev.files.read(p), path)
  const pop = await page.evaluate(() => [...document.querySelectorAll('[role=listbox],[role=menu],[data-radix-popper-content-wrapper]')].filter(e=>e.offsetParent).map(e=>e.innerText.slice(0,80)).join(' || '))
  console.log(`### ${c.name}\n${JSON.stringify(String(md).split('\n').slice(-6).join('\n'))}${pop ? '\n  popup: ' + JSON.stringify(pop) : ''}`)
  await page.keyboard.press('Escape')
}
await page.screenshot({ path: '/tmp/w/probe/last.png' })
await b.close()

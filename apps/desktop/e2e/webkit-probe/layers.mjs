// Temporary probe (WebKit): the compositing layers of an open note, why each exists, and which ones repaint while it scrolls.
import { pageSession } from './wkprof.mjs'
import { webkit, openVault, settled } from './lib.mjs'
import { SYNTH } from './synth-notes.mjs'

const TARGETS = (process.env.TARGETS ?? 'long,work120').split(',')
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const HOSTS = [
  'Input/Readwise/Articles/Galhanlo Kelbrami Voice Fenzeti Chozeka 375.md',
  'Input/Readwise/Articles/Growth Rosfenlo Kelruka Growth Rupello 324.md',
  'Input/Readwise/Articles/Outcome Tortimi Marmicho Agent Lokalo 399.md',
]
const PATHS = {
  short: 'Input/Readwise/Articles/Velocity Chochomi Samika Norruka Martorti 250.md',
  long: 'Input/Readwise/Books/The Long Import.md',
  work120: HOSTS[0],
  work30: HOSTS[1],
  prose120: HOSTS[2],
}

const browser = await webkit.launch()
const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage()
page.setDefaultTimeout(180000)
await openVault(page)
await page.evaluate(
  (notes) => {
    for (const n of notes) window.__koreDev.files.write(n.path, n.text)
  },
  SYNTH.map((n, i) => ({ path: HOSTS[i], text: n.text })),
)
await sleep(2000)
const session = pageSession()
await session.send('DOM.getDocument')
await session
  .send('LayerTree.enable')
  .catch((e) => console.log('LayerTree.enable failed', String(e).slice(0, 200)))

async function describe(nodeId) {
  try {
    const { object } = await session.send('DOM.resolveNode', { nodeId })
    const { result } = await session.send('Runtime.callFunctionOn', {
      objectId: object.objectId,
      functionDeclaration:
        'function(){ const e = this.nodeType === 1 ? this : this.parentElement; if (!e) return String(this.nodeName); const inNote = e.closest(".ProseMirror") ? " [in note]" : ""; return e.tagName.toLowerCase() + (e.id ? "#" + e.id : "") + "." + String(e.getAttribute("class") || "").split(/\\s+/).slice(0, 5).join(".") + inNote }',
      returnByValue: true,
    })
    return String(result.value)
  } catch (e) {
    return `(node ${nodeId}: ${String(e).slice(0, 60)})`
  }
}

async function snapshot() {
  const { root } = await session.send('DOM.getDocument')
  const { layers } = await session.send('LayerTree.layersForNode', { nodeId: root.nodeId })
  return layers
}

for (const name of TARGETS) {
  const path = PATHS[name]
  await page.evaluate(
    (p) => window.__koreDev.openLink(`kore://note/${encodeURIComponent(p)}`),
    path,
  )
  await page.waitForFunction(
    (p) => {
      const tab = [...document.querySelectorAll('[role="tab"]')].find(
        (t) => t.getAttribute('data-tab-key') === `note:${p}`,
      )
      const pm = document.querySelector(
        '.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface',
      )
      return tab?.getAttribute('aria-selected') === 'true' && pm !== null && pm.children.length > 3
    },
    path,
    { timeout: 120000, polling: 100 },
  )
  await settled(page, 1500)
  await sleep(2000)
  const info = await page.evaluate(() => {
    const pm = document.querySelector(
      '.kore-swipe-page:not([inert]) .ProseMirror.kore-note-surface',
    )
    let sc = pm
    while (
      sc &&
      !(sc.scrollHeight > sc.clientHeight + 4 && /auto|scroll/.test(getComputedStyle(sc).overflowY))
    )
      sc = sc.parentElement
    window.__sc = sc
    const r = sc.getBoundingClientRect()
    return { x: r.left + r.width / 2, y: r.top + r.height / 2, scrollHeight: sc.scrollHeight }
  })
  await page.mouse.move(info.x, info.y)
  const before = await snapshot()
  const mem = (ls) => ls.reduce((a, l) => a + (l.memory ?? 0), 0)
  console.log(
    `\n######## ${name}: ${before.length} compositing layers, ${(mem(before) / 1048576).toFixed(1)} MB of backing store; scroll height ${info.scrollHeight}`,
  )
  const reasonsCount = new Map()
  const rows = []
  for (const layer of before) {
    let reasons = {}
    try {
      reasons =
        (await session.send('LayerTree.reasonsForCompositingLayer', { layerId: layer.layerId }))
          .compositingReasons ?? {}
    } catch {}
    const list = Object.entries(reasons)
      .filter(([, v]) => v === true)
      .map(([k]) => k)
    for (const r of list) reasonsCount.set(r, (reasonsCount.get(r) ?? 0) + 1)
    rows.push({ layer, list })
  }
  console.log(
    `   reasons: ${[...reasonsCount.entries()]
      .sort((a, b) => b[1] - a[1])
      .map(([k, v]) => `${k} ${v}`)
      .join(', ')}`,
  )
  rows.sort((a, b) => (b.layer.memory ?? 0) - (a.layer.memory ?? 0))
  for (const { layer, list } of rows.slice(0, Number(process.env.SHOW ?? 30))) {
    const b = layer.compositedBounds ?? layer.bounds ?? {}
    console.log(
      `   ${((layer.memory ?? 0) / 1048576).toFixed(2).padStart(7)} MB  ${String(Math.round(b.width ?? 0)).padStart(5)}x${String(Math.round(b.height ?? 0)).padEnd(6)} paints ${String(layer.paintCount ?? 0).padStart(4)}  ${list.join('+') || '(no reason given)'}  ${await describe(layer.nodeId)}${layer.isGeneratedContent ? ' ::' + (layer.pseudoElement ?? 'generated') : ''}`,
    )
  }
  // scroll two seconds, then see which layers were painted again and whether the set of layers changed
  for (let i = 0; i < 120; i++) {
    await page.mouse.wheel(0, 60)
    await sleep(8)
  }
  await sleep(600)
  const after = await snapshot()
  const beforeById = new Map(before.map((l) => [l.layerId, l]))
  const repainted = after
    .map((l) => ({
      l,
      delta: (l.paintCount ?? 0) - (beforeById.get(l.layerId)?.paintCount ?? 0),
      isNew: !beforeById.has(l.layerId),
    }))
    .filter((x) => x.delta > 0 || x.isNew)
    .sort((a, b) => b.delta - a.delta)
  const afterIds = new Set(after.map((l) => l.layerId))
  console.log(
    `   after 120 wheel steps: ${after.length} layers (${after.filter((l) => !beforeById.has(l.layerId)).length} new, ${before.filter((l) => !afterIds.has(l.layerId)).length} gone), ${(mem(after) / 1048576).toFixed(1)} MB; layers painted again: ${repainted.length}`,
  )
  for (const { l, delta, isNew } of repainted.slice(0, 14)) {
    const b = l.compositedBounds ?? l.bounds ?? {}
    console.log(
      `      +${String(delta).padStart(4)} paints ${isNew ? '(new) ' : ''}${String(Math.round(b.width ?? 0)).padStart(5)}x${String(Math.round(b.height ?? 0)).padEnd(6)} ${((l.memory ?? 0) / 1048576).toFixed(2)} MB  ${await describe(l.nodeId)}`,
    )
  }
}
await browser.close()

// Kore Native for Mac's frame budgets: reads the bench's native-perf.json and
// ci/frame-budgets.json, prints one table of every key action (time to the
// drawn frame, longest main-thread turn while it settles) and fails when a
// median is over its ceiling. The goal for every `turn.*` is 8.3 ms, one
// frame at 120 Hz; a ceiling above it is today's measure on the runner and
// only ever goes down (as Tauri's apps/desktop/e2e/perf-budgets.json).
import { readFileSync } from 'node:fs'

const [perfPath, budgetsPath] = process.argv.slice(2)
const { metrics } = JSON.parse(readFileSync(perfPath, 'utf8'))
const { budgets = {}, reference } = JSON.parse(readFileSync(budgetsPath, 'utf8'))
const frame = 1000 / 120

// The runner's speed: the bench's fixed off-screen page (runner.reference)
// against the speed the ceilings were set on. Every ceiling scales by it,
// up on a slow runner and down on a fast one, so the gate measures Kore,
// not the machine it got.
const measured = metrics['runner.reference']?.median
const scale = reference && measured ? measured / reference : 1
if (measured)
  console.log(
    `runner reference ${measured.toFixed(1)} ms${reference ? ` (ceilings set at ${reference} ms: x${scale.toFixed(2)})` : ', no reference set yet: ceilings as written'}\n`,
  )

const names = [
  ...new Set(
    Object.keys(metrics)
      .filter((k) => k.startsWith('action.'))
      .map((k) => k.slice(7)),
  ),
].sort()
const fmt = (v) => (v === undefined ? '' : v.toFixed(1))
const rows = [['action', 'to frame ms', 'longest turn ms (median)', 'p95', 'ceiling', '']]
let failed = 0
for (const name of names) {
  const action = metrics[`action.${name}`]
  const turn = metrics[`turn.${name}`]
  const ceiling =
    budgets[`turn.${name}`] === undefined ? undefined : budgets[`turn.${name}`] * scale
  const over = ceiling !== undefined && turn.median > ceiling
  if (over) failed++
  rows.push([
    name,
    fmt(action?.median),
    fmt(turn?.median),
    fmt(turn?.p95),
    fmt(ceiling),
    over ? 'OVER' : turn.median <= frame ? 'in one frame' : '',
  ])
}
for (let [key, ceiling] of Object.entries(budgets)) {
  if (key.startsWith('turn.')) continue
  const m = metrics[key]
  if (!m) continue
  ceiling *= scale
  const over = m.median > ceiling
  if (over) failed++
  rows.push([key, fmt(m.median), '', fmt(m.p95), fmt(ceiling), over ? 'OVER' : ''])
}
console.log(rows.map((r) => `| ${r.join(' | ')} |`).join('\n'))
if (failed) {
  console.error(`\n${failed} over budget. Make it faster; never raise a ceiling.`)
  process.exit(1)
}

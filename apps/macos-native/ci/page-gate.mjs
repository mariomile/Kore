// The live pages' speed gate: the bench of a vault with no pages against the
// same vault with twenty (`-KoreBenchPages`, KoreMac/App/Bench.swift). Fails
// when having them makes an action slower than runner noise explains.
//
//   node ci/page-gate.mjs <none.json> <twenty.json>
import { readFileSync } from 'node:fs'

const [none, twenty] = process.argv
  .slice(2)
  .map((path) => JSON.parse(readFileSync(path, 'utf8')).metrics)

// Two runs of one build differ by about this much on a runner.
const allowed = (base) => base * 1.25 + 4
// What a page is measured against: the same action with none.
const twins = { keystrokeBesidePage: 'dayKeystroke', saveBlockBesidePage: 'daySaveBlock' }
const compared = ['noteOpen', 'tabSwitch', 'keystroke', 'saveBlock', 'dayKeystroke', 'daySaveBlock']

const rows = [
  ...compared.map((name) => [name, none[name], twenty[name]]),
  ...Object.entries(twins).map(([name, twin]) => [name, none[twin], twenty[name]]),
]
const fmt = (metric) => (metric ? metric.median.toFixed(1) : 'missing')
let failed = 0
console.log('| action | no pages, ms | 20 pages, ms | |\n| --- | --- | --- | --- |')
for (const [name, base, now] of rows) {
  const isOver = !base || !now || now.median > allowed(base.median)
  if (isOver) failed++
  console.log(`| ${name} | ${fmt(base)} | ${fmt(now)} | ${isOver ? 'OVER' : ''} |`)
}
for (const name of ['startupList', 'memoryMB', 'idleCPUPercent', 'pageTurn'])
  console.log(`| ${name} (not gated) | ${fmt(none[name])} | ${fmt(twenty[name])} | |`)
if (failed) {
  console.error(`${failed} actions slower with live pages in the vault`)
  process.exit(1)
}

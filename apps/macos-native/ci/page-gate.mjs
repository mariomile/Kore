// The live pages' speed gate: the bench of a vault with no pages against the
// same vault with twenty (`-KoreBenchPages`, KoreMac/App/Bench.swift). Fails
// when having them makes an action slower than runner noise explains.
//
//   node ci/page-gate.mjs <folder of runs with none> <folder of runs with twenty>
//
// The runs take turns (twenty, none, none, twenty), so that a machine that
// slows down slows both; each action is the median of all its samples. The
// start is the best one instead: the first run finds the machine cold.
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

const median = (values) => {
  const sorted = values.toSorted((low, high) => low - high),
    half = sorted.length >> 1
  return sorted.length % 2 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2
}
const load = (folder) => {
  const samples = {}
  for (const file of readdirSync(folder).filter((name) => name.endsWith('.json')))
    for (const [name, { values }] of Object.entries(
      JSON.parse(readFileSync(join(folder, file), 'utf8')).metrics,
    ))
      (samples[name] ??= []).push(...values)
  const middle = (name, values) => (name === 'startupList' ? Math.min(...values) : median(values))
  return Object.fromEntries(
    Object.entries(samples).map(([name, values]) => [
      name,
      { value: middle(name, values), values },
    ]),
  )
}
const [none, twenty] = process.argv.slice(2).map(load)

// Two runs of one build differ by about this much on a runner.
const allowed = (base) => base * 1.25 + 4
// The time the app takes to list the vault swings more.
const allowedAtStart = (base) => base * 1.5 + 30
// What a page is measured against: the same split with a note in its place.
const twins = {
  keystrokeBesidePage: 'keystrokeBesideNote',
  saveBlockBesidePage: 'saveBlockBesideNote',
  noteOpenFromPage: 'noteOpenFromNote',
  tabSwitchToPage: 'tabSwitchToNote',
}
const compared = ['noteOpen', 'tabSwitch', 'keystroke', 'saveBlock', 'dayKeystroke', 'daySaveBlock']

const rows = [
  ...compared.map((name) => [name, none[name], twenty[name], allowed]),
  ...Object.entries(twins).map(([name, twin]) => [name, none[twin], twenty[name], allowed]),
  ['startupList', none.startupList, twenty.startupList, allowedAtStart],
]
const fmt = (metric) =>
  metric ? `${metric.value.toFixed(1)} (${metric.values.length})` : 'missing'
let failed = 0
console.log(
  '| action | no pages, ms (samples) | 20 pages, ms (samples) | |\n| --- | --- | --- | --- |',
)
for (const [name, base, now, limit] of rows) {
  const isOver = !base || !now || now.value > limit(base.value)
  if (isOver) failed++
  console.log(`| ${name} | ${fmt(base)} | ${fmt(now)} | ${isOver ? 'OVER' : ''} |`)
}
for (const name of ['memoryMB', 'idleCPUPercent', 'pageTurn'])
  console.log(`| ${name} (not gated) | ${fmt(none[name])} | ${fmt(twenty[name])} | |`)
if (failed) {
  console.error(`${failed} actions slower with live pages in the vault`)
  process.exit(1)
}

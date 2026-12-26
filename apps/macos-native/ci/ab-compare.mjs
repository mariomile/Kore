// Two builds measured on one runner, runs alternated (head, base, head, ...),
// so a fast or slow machine moves both alike: the table compares medians of
// every run's values per metric. A run takes its samples in the same order (the
// same notes, one by one), so "best of each" takes every sample at its fastest
// run and averages them: a busy moment of the runner drops out.
// Usage: node ci/ab-compare.mjs head-dir base-dir
// where each dir holds run-*.json written by `-KoreBench`.
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

const [headDir, baseDir] = process.argv.slice(2)
const load = (dir) => {
  const values = {}
  const runs = {}
  const lists = {}
  for (const file of readdirSync(dir).filter((f) => f.endsWith('.json'))) {
    const metrics = JSON.parse(readFileSync(join(dir, file), 'utf8')).metrics ?? {}
    for (const [name, m] of Object.entries(metrics)) {
      ;(values[name] ??= []).push(...m.values)
      ;(runs[name] ??= []).push(median(m.values))
      ;(lists[name] ??= []).push(m.values)
    }
  }
  return { values, runs, lists }
}
const median = (a) => {
  const s = [...a].sort((x, y) => x - y)
  return s.length
    ? s.length % 2
      ? s[(s.length - 1) / 2]
      : (s[s.length / 2 - 1] + s[s.length / 2]) / 2
    : NaN
}
const { values: head, runs: headRuns, lists: headLists } = load(headDir)
const { values: base, runs: baseRuns, lists: baseLists } = load(baseDir)
/** The mean of every sample at its fastest run; NaN when runs differ in length. */
const best = (lists) => {
  const count = lists[0].length
  if (!count || lists.some((list) => list.length !== count)) return NaN
  const fastest = lists[0].map((_, at) => Math.min(...lists.map((list) => list[at])))
  return fastest.reduce((sum, ms) => sum + ms, 0) / count
}
const perRun = (medians) => medians.map((ms) => ms.toFixed(0)).join(' ')
const names = Object.keys(head)
  .filter((n) => n in base && !n.startsWith('drop.'))
  .sort()
console.log(
  '| metric | base median | head median | change | best of each, base | best of each, head | samples (base/head) | each run, base | each run, head |',
)
console.log('|---|---|---|---|---|---|---|---|---|')
for (const name of names) {
  const b = median(base[name])
  const h = median(head[name])
  const change = b ? `${(((h - b) / b) * 100).toFixed(0)}%` : ''
  console.log(
    `| ${name} | ${b.toFixed(1)} | ${h.toFixed(1)} | ${change} | ${best(baseLists[name]).toFixed(1)} | ${best(headLists[name]).toFixed(1)} | ${base[name].length}/${head[name].length} | ${perRun(baseRuns[name])} | ${perRun(headRuns[name])} |`,
  )
}

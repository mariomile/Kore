// Two builds measured on one runner, runs alternated (head, base, head, ...),
// so a fast or slow machine moves both alike: the table compares medians of
// every run's values per metric. Usage:
// node ci/ab-compare.mjs head-dir base-dir [again-dir]
// where each dir holds run-*.json written by `-KoreBench`. `again` is the base
// build measured a second time: a change no larger than its own is the machine.
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

const load = (dir) =>
  readdirSync(dir)
    .filter((file) => file.endsWith('.json'))
    .sort()
    .map((file) => JSON.parse(readFileSync(join(dir, file), 'utf8')).metrics ?? {})
const median = (values) => {
  const sorted = [...values].sort((one, other) => one - other)
  const middle = sorted.length >> 1
  if (!sorted.length) return NaN
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}
const [head, base, again] = process.argv.slice(2).map(load)
const values = (runs, name) => runs.flatMap((run) => run[name]?.values ?? [])
const perRun = (runs, name) =>
  runs.map((run) => median(run[name]?.values ?? []).toFixed(0)).join(' ')
const change = (from, to) => (from ? `${(((to - from) / from) * 100).toFixed(0)}%` : '')

const names = [...new Set(head.flatMap(Object.keys))]
  .filter((name) => values(base, name).length && !name.startsWith('drop.'))
  .sort()
console.log(
  '| metric | base median | head median | change | base again | samples (base/head) | each run: base, head |',
)
console.log('|---|---|---|---|---|---|---|')
for (const name of names) {
  const before = median(values(base, name))
  const after = median(values(head, name))
  const same = again ? change(before, median(values(again, name))) : ''
  console.log(
    `| ${name} | ${before.toFixed(1)} | ${after.toFixed(1)} | ${change(before, after)} | ${same} | ${values(base, name).length}/${values(head, name).length} | ${perRun(base, name)}, ${perRun(head, name)} |`,
  )
}

// Two builds measured on one runner, runs alternated (head, base, head, ...),
// so a fast or slow machine moves both alike: the table compares medians of
// every run's values per metric. Usage: node ci/ab-compare.mjs head-dir base-dir
// where each dir holds run-*.json written by `-KoreBench`.
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

const [headDir, baseDir] = process.argv.slice(2)
const load = (dir) => {
  const values = {}
  for (const file of readdirSync(dir).filter((f) => f.endsWith('.json'))) {
    const metrics = JSON.parse(readFileSync(join(dir, file), 'utf8')).metrics ?? {}
    for (const [name, m] of Object.entries(metrics)) (values[name] ??= []).push(...m.values)
  }
  return values
}
const median = (a) => {
  const s = [...a].sort((x, y) => x - y)
  return s.length
    ? s.length % 2
      ? s[(s.length - 1) / 2]
      : (s[s.length / 2 - 1] + s[s.length / 2]) / 2
    : NaN
}
const head = load(headDir)
const base = load(baseDir)
const names = Object.keys(head)
  .filter((n) => n in base && !n.startsWith('drop.'))
  .sort()
console.log('| metric | base median | head median | change | samples (base/head) |')
console.log('|---|---|---|---|---|')
for (const name of names) {
  const b = median(base[name])
  const h = median(head[name])
  const change = b ? `${(((h - b) / b) * 100).toFixed(0)}%` : ''
  console.log(
    `| ${name} | ${b.toFixed(1)} | ${h.toFixed(1)} | ${change} | ${base[name].length}/${head[name].length} |`,
  )
}

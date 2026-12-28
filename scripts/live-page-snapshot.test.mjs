import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import test from 'node:test'

const SNAPSHOT = join(
  import.meta.dirname,
  '../apps/ios-native/KoreNative/Web/live-page-snapshot.js',
)

/** One line's `const <name> = …` of the snapshot, which runs as a function's body. */
function snapshotConstant(name) {
  const [, value] = new RegExp(`^const ${name} = (.+)$`, 'm').exec(readFileSync(SNAPSHOT, 'utf8'))
  return new Function(`return ${value}`)()
}

test('only a color you can see through is clear', () => {
  const isClear = snapshotConstant('isClear')
  const seen = ['rgb(0, 0, 0)', 'rgb(255, 0, 0)', 'rgba(0, 0, 0, 0.5)', 'rgba(0, 0, 0, 1)']
  const wide = ['color(srgb 1 0 0)', 'oklch(0.5 0.1 0)', 'color(srgb 0 0 0 / 0.4)']
  for (const color of [...seen, ...wide]) assert.equal(isClear(color), false, color)
  const clear = ['transparent', 'rgba(0, 0, 0, 0)', 'color(srgb 0 0 0 / 0)', 'rgb(0 0 0 / 0%)']
  for (const color of clear) assert.equal(isClear(color), true, color)
})

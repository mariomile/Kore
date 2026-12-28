import assert from 'node:assert/strict'
import { test } from 'node:test'
import { privateLines } from './check-native-samples.mjs'

const file = 'apps/ios-native/KoreNativeTests/SampleTests.swift'

test('a line that names the owner, the vault or a private folder is found', () => {
  const text = [
    'let ok = "Ada"',
    '/// Mario asked for this',
    'let root = "/Users/mario/Vaults/x"',
    '"marioverse.zip"',
    '// see /mnt/project-files/spec.md',
    'https://x.com/mariomile/status/1',
  ].join('\n')
  assert.deepEqual(
    privateLines(file, text),
    [2, 3, 4, 5, 6].map((line) => `${file}:${line}`),
  )
})

test("the repo's address and invented names pass", () => {
  assert.deepEqual(privateLines(file, 'https://github.com/mariomile/Kore\n"Marta Colombo"'), [])
})

test('a file keeps what the app ships and gains nothing', () => {
  const demo = 'apps/ios-native/KoreNative/Chat/DemoEngine.swift'
  assert.deepEqual(privateLines(demo, '"chat with Mario"'), [])
  assert.equal(privateLines(demo, '"chat with Mario"\n// Mario').length, 2)
})

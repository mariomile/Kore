import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

const SCRIPT = fileURLToPath(new URL('./ci-plan.mjs', import.meta.url))

function plan(event, ...files) {
  const output = execFileSync('node', [SCRIPT, event], {
    input: files.join('\n'),
    encoding: 'utf8',
  })
  return Object.fromEntries(
    output
      .trim()
      .split('\n')
      .map((line) => line.split('=')),
  )
}

test('a change to the Native apps alone skips the Tauri jobs', () => {
  const files = [
    'apps/macos-native/KoreMac/App/Updates.swift',
    'apps/ios-native/KoreNative/Vault/TagTree.swift',
    'apps/native-core/Package.swift',
    '.github/workflows/macos-native-proto.yml',
    'scripts/native-ci-plan.mjs',
    'apps/ios-native/CHANGELOG.md',
  ]
  assert.deepEqual(plan('pull_request', ...files), { app: 'false', rust: 'false' })
})

test('one Tauri file beside the Native ones brings the Tauri jobs back', () => {
  const files = ['apps/macos-native/project.yml', 'packages/core/src/index.ts']
  assert.deepEqual(plan('pull_request', ...files), { app: 'true', rust: 'false' })
})

test('a push to master is scoped like the pull request it came from', () => {
  assert.deepEqual(plan('push', 'docs/STATE.md'), { app: 'false', rust: 'false' })
  assert.deepEqual(plan('push', 'crates/embed/src/lib.rs'), { app: 'true', rust: 'true' })
})

test('a nightly or manual run does everything', () => {
  assert.deepEqual(plan('schedule'), { app: 'true', rust: 'true' })
  assert.deepEqual(plan('workflow_dispatch'), { app: 'true', rust: 'true' })
})

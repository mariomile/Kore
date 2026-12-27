import assert from 'node:assert/strict'
import { test } from 'node:test'
import { missingGuard } from './check-fix-guard.mjs'

function diffOf(...files) {
  return files.map((file) => `diff --git a/${file} b/${file}\n+changed\n`).join('')
}
const reason = (title, body, diff) => missingGuard({ title, body, diff })
const caret = 'apps/desktop/src/editor/caret.ts'

test('a fix of the product alone is stopped', () => {
  assert.match(reason('fix: the caret stays', '', diffOf(caret)), /No test:/)
  assert.match(
    reason(
      'fix(ios-native): the caret stays',
      'No test: no',
      diffOf('apps/ios-native/KoreNative/UI/Caret.swift'),
    ),
    /No test:/,
  )
})

test('a test, a rule or a line in the list is a check', () => {
  for (const guard of [
    'apps/desktop/src/editor/caret.test.ts',
    'apps/ios-native/KoreNativeTests/CaretTests.swift',
    'apps/macos-native/KoreMacUITests/CaretFlowUITests.swift',
    'apps/cli/tests/cli.rs',
    'scripts/check-native-rules.mjs',
  ]) {
    assert.equal(reason('fix: the caret stays', '', diffOf(caret, guard)), null, guard)
  }
  const rust = 'diff --git a/crates/embed/src/lib.rs b/crates/embed/src/lib.rs\n+    #[test]\n'
  assert.equal(reason('fix: the model loads', '', rust), null)
})

test('a check only cut, or a line that names none, is not one', () => {
  const cut = 'diff --git a/a.test.ts b/a.test.ts\n--- a/a.test.ts\n+++ b/a.test.ts\n-gone\n'
  assert.match(reason('fix: the caret stays', '', diffOf(caret) + cut), /No test:/)
  const list = (guard) =>
    `diff --git a/scripts/past-bugs/kore-t.tsv b/scripts/past-bugs/kore-t.tsv\n+abcdef0\t${guard}\tfix: the caret\n`
  assert.match(reason('fix: the caret stays', '', diffOf(caret) + list('none')), /No test:/)
  assert.match(
    reason('fix: the caret stays', '', diffOf(caret) + list('near a.test.ts')),
    /No test:/,
  )
  assert.equal(reason('fix: the caret stays', '', diffOf(caret) + list('a.test.ts#keeps it')), null)
})

test('a written reason is enough, other pull requests are left alone', () => {
  assert.equal(
    reason(
      'fix: the caret stays',
      'Why.\r\nNo test: only a real keyboard shows it\r\n',
      diffOf(caret),
    ),
    null,
  )
  assert.equal(reason('feat: a new caret', '', diffOf(caret)), null)
  assert.equal(reason('fix: a typo in the guide', '', diffOf('docs/design.md')), null)
})

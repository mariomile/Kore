import assert from 'node:assert/strict'
import { test } from 'node:test'
import { countGuards, readList, wrongLine } from './check-past-bugs.mjs'

const files = { 'a.test.ts': "it('keeps the caret in view', () => {})" }
const read = (file) => files[file] ?? null
const bug = (guard) => ({ commit: 'abcdef012', guard, subject: 'fix: the caret' })

test('a guard that is still there is fine', () => {
  for (const guard of [
    'a.test.ts#keeps the caret in view',
    'near a.test.ts',
    'build',
    'none',
    'none: only a phone shows it',
  ]) {
    assert.equal(wrongLine(bug(guard), read), null, guard)
  }
})

test('a guard renamed, removed or misspelled is told', () => {
  assert.match(wrongLine(bug('a.test.ts#keeps the caret still'), read), /no longer has/)
  assert.match(wrongLine(bug('b.test.ts#anything'), read), /is gone/)
  assert.match(wrongLine(bug('near b.test.ts'), read), /is gone/)
  assert.match(wrongLine(bug('a.test.ts'), read), /not a guard/)
  assert.match(wrongLine({ commit: 'abcdef012' }, read), /needs a commit/)
})

test('a guard that is skipped is no guard', () => {
  const skipped = () => "it.skip('keeps the caret in view', () => {})"
  assert.match(wrongLine(bug('a.test.ts#keeps the caret in view'), skipped), /skips/)
  assert.match(
    wrongLine(bug('a.test.ts#keeps the caret in view'), () => "// it('keeps the caret in view')"),
    /skips/,
  )
})

test('a Swift test that waits for a variable nothing sets is no guard', () => {
  const swift = () => `final class IndexTests: XCTestCase {
    func testAQuickRead() throws {
        guard let path = env["KORE_PERF_VAULT"] else { throw XCTSkip("set it to time a read") }
    }

    func testAPlainRead() throws {
        XCTAssertEqual(1, 1)
    }
}`
  const check = (name, isSet) => wrongLine(bug(`IndexTests.swift#${name}`), swift, isSet)
  assert.match(
    check('testAQuickRead', () => false),
    /always skips/,
  )
  assert.equal(
    check('testAQuickRead', (name) => name === 'KORE_PERF_VAULT'),
    null,
  )
  assert.equal(
    check('testAPlainRead', () => false),
    null,
  )
})

test('nor is one in a describe that waits for it', () => {
  const bench = () => `describe.skipIf(process.env.KORE_BENCH === undefined)('bench', () => {
  it('lists many notes', () => {})
})`
  const guard = bug('bench.test.ts#lists many notes')
  assert.match(
    wrongLine(guard, bench, () => false),
    /KORE_BENCH/,
  )
  assert.equal(wrongLine(guard, bench), null)
})

test('lines are read with their number, notes are skipped', () => {
  const [first, second] = readList(
    '# a note\nabcdef012\tbuild\tfix: one\n\nabcdef013\tnone\tfix: two\n',
  )
  assert.deepEqual(
    [first.number, first.guard, second.number, second.subject],
    [2, 'build', 4, 'fix: two'],
  )
})

test('a test near a bug is not counted as its own check', () => {
  const bugs = ['a.test.ts#x', 'build', 'near a.test.ts', 'none: why'].map(bug)
  assert.deepEqual(countGuards(bugs), { all: 4, own: 2, near: 1, none: 1 })
})

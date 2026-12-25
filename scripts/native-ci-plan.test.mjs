import assert from 'node:assert/strict'
import { test } from 'node:test'

import { nearestBase, planTests, testClasses } from './native-ci-plan.mjs'

function plan(overrides) {
  return planTests({
    full: false,
    message: 'fix: something',
    changed: [],
    asked: [],
    smoke: ['DailyFlowUITests'],
    files: {
      'DailyFlowUITests.swift': { DailyFlowUITests: [] },
      'PickerFlowUITests.swift': {
        PickerFlowUITests: ['testPick'],
        AwayCardFlowUITests: ['testAway'],
      },
      'TagTreeTests.swift': { TagTreeTests: [] },
    },
    ...overrides,
  })
}

test('a branch that touched no test runs the smoke ones', () => {
  assert.deepEqual(plan({ changed: ['App/Unrelated.swift', ''] }), {
    owed: true,
    full: false,
    tests: ['DailyFlowUITests'],
  })
})

test('a changed test file brings all its classes, a changed source its namesake', () => {
  const changed = ['x/KoreMacUITests/PickerFlowUITests.swift', 'x/Vault/TagTree.swift']
  assert.deepEqual(plan({ changed }).tests, [
    'AwayCardFlowUITests',
    'DailyFlowUITests',
    'PickerFlowUITests',
    'TagTreeTests',
  ])
})

test('the full pass comes from the caller or from [full] in the commit', () => {
  assert.deepEqual(plan({ full: true, asked: ['PickerFlowUITests'] }), {
    owed: true,
    full: true,
    tests: [],
  })
  assert.equal(plan({ message: 'fix: all of it [full]' }).full, true)
})

test('a change outside the app owes no run, unless a test is asked for', () => {
  assert.equal(plan({ changed: [''] }).owed, false)
  assert.equal(plan({ changed: [''], asked: ['PickerFlowUITests'] }).owed, true)
})

test('a test asked by name joins the plan, and one that does not exist fails it', () => {
  assert.ok(
    plan({ asked: ['PickerFlowUITests/testPick'] }).tests.includes('PickerFlowUITests/testPick'),
  )
  assert.throws(() => plan({ asked: ['PikerFlowUITests'] }), /PikerFlowUITests/)
  assert.throws(() => plan({ asked: ['PickerFlowUITests/testPik'] }), /testPik/)
  assert.throws(() => plan({ asked: ['PickerFlowUITests/testAway'] }), /testAway/)
  assert.throws(() => plan({ asked: ['PickerFlowUITests;rm'] }), /no such test/)
  assert.throws(() => plan({ full: true, asked: ['PikerFlowUITests'] }), /PikerFlowUITests/)
})

test('a Swift source gives each class its own test methods, and no shared base class', () => {
  const source = [
    'class KoreFlowTestCase: XCTestCase {',
    '}',
    'final class PickerFlowUITests: KoreFlowTestCase {',
    '  func testPick() throws {}',
    '  private func helper() {}',
    '}',
    '@MainActor final class AwayCardFlowUITests: KoreFlowTestCase {',
    '  func testAway() async {}',
    '}',
  ].join('\n')
  assert.deepEqual(testClasses(source), {
    PickerFlowUITests: ['testPick'],
    AwayCardFlowUITests: ['testAway'],
  })
})

/** Git as `nearestBase` asks it: each branch's merge base with HEAD, and how far under HEAD it is. */
function fakeGit(bases, distances) {
  return (command, ...rest) => {
    if (command === 'rev-parse') return 'head'
    if (command === 'for-each-ref') return bases[rest[0].replace('refs/remotes/', '')] ?? ''
    if (command === 'merge-base') return bases[rest[0]]
    return String(distances[rest[1].split('..')[0]])
  }
}

test('a branch cut from the coming version is compared with it', () => {
  const run = fakeGit({ 'origin/owner': 'old', 'origin/owner-next': 'new' }, { old: 90, new: 2 })
  assert.equal(nearestBase(['origin/owner', 'origin/owner-next'], run), 'new')
})

test('the coming version itself is compared with the owner branch', () => {
  const run = fakeGit({ 'origin/owner': 'old', 'origin/owner-next': 'head' }, { old: 90, head: 0 })
  assert.equal(nearestBase(['origin/owner', 'origin/owner-next'], run), 'old')
})

test('without a coming version the owner branch is the base', () => {
  const run = fakeGit({ 'origin/owner': 'old' }, { old: 3 })
  assert.equal(nearestBase(['origin/owner', 'origin/owner-next'], run), 'old')
})

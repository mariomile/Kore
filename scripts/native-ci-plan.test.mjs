import assert from 'node:assert/strict'
import { test } from 'node:test'

import { planTests, testClasses } from './native-ci-plan.mjs'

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

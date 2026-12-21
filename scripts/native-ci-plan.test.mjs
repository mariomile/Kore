import assert from 'node:assert/strict'
import { test } from 'node:test'

import { planTests } from './native-ci-plan.mjs'

function plan(overrides) {
  return planTests({
    full: false,
    message: 'fix: something',
    changed: [],
    asked: [],
    smoke: ['DailyFlowUITests'],
    classes: {
      'DailyFlowUITests.swift': ['DailyFlowUITests'],
      'PickerFlowUITests.swift': ['PickerFlowUITests', 'AwayCardFlowUITests'],
      'TagTreeTests.swift': ['TagTreeTests'],
    },
    ...overrides,
  })
}

test('a branch that touched no test runs the smoke ones', () => {
  assert.deepEqual(plan({ changed: ['App/Unrelated.swift', ''] }), {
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
  assert.deepEqual(plan({ full: true, asked: ['PickerFlowUITests'] }), { full: true, tests: [] })
  assert.equal(plan({ message: 'fix: all of it [full]' }).full, true)
})

test('a test asked by name joins the plan, and one that does not exist fails it', () => {
  assert.ok(
    plan({ asked: ['PickerFlowUITests/testPick'] }).tests.includes('PickerFlowUITests/testPick'),
  )
  assert.throws(() => plan({ asked: ['PikerFlowUITests'] }), /PikerFlowUITests/)
  assert.throws(() => plan({ asked: ['PickerFlowUITests;rm'] }), /no such test/)
  assert.throws(() => plan({ full: true, asked: ['PikerFlowUITests'] }), /PikerFlowUITests/)
})

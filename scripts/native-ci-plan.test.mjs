import assert from 'node:assert/strict'
import { test } from 'node:test'

import {
  changeBase,
  nearestBase,
  planLooks,
  planParts,
  planTests,
  testClasses,
} from './native-ci-plan.mjs'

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
  assert.equal(plan({ changed: ['App/Any.swift'], message: 'fix: all of it [full]' }).full, true)
})

test('a change outside the app owes no run, unless a test is asked for', () => {
  assert.equal(plan({ changed: [''] }).owed, false)
  assert.equal(plan({ changed: [''], asked: ['PickerFlowUITests'] }).owed, true)
})

test('Markdown alone owes no run, and [full] in its commit asks for none', () => {
  const notes = plan({ changed: ['apps/x/CHANGELOG.md'], message: 'docs: notes [full]' })
  assert.deepEqual([notes.owed, notes.full], [false, false])
  assert.equal(plan({ changed: ['apps/x/CHANGELOG.md', 'apps/x/project.yml'] }).owed, true)
})

test('a run that cannot tell what changed is owed, with the smoke tests', () => {
  assert.deepEqual(plan({ changed: null }), {
    owed: true,
    full: false,
    tests: ['DailyFlowUITests'],
  })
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

test('a full pass gives every class to one Mac, and a class it cannot see to the first', () => {
  const files = {
    'One.swift': { AUITests: ['testA', 'testB', 'testC'], BUITests: ['testA'] },
    'Two.swift': { CUITests: ['testA', 'testB'], DUITests: ['testA'] },
  }
  const parts = planParts({ scope: 'full', tests: [] }, { target: 'App', files, machines: 2 })
  assert.deepEqual(parts, [
    { name: 'full, units', units: true, flows: '' },
    {
      name: 'full, flows 1',
      units: false,
      flows: '-only-testing:App -skip-testing:App/CUITests -skip-testing:App/BUITests',
    },
    {
      name: 'full, flows 2',
      units: false,
      flows: '-only-testing:App/CUITests -only-testing:App/BUITests',
    },
  ])
})

test('a full pass in two looks gives every class to one Mac of each look', () => {
  const files = {
    'One.swift': { ATests: ['testA', 'testB'], BTests: ['testA'], CTests: ['testA'] },
  }
  const looks = ['light', 'dark']
  const parts = planLooks({ scope: 'full', tests: [] }, { looks, files, machines: 2 })
  assert.deepEqual(parts, [
    { name: 'full, units', look: 'light', units: true, flows: '' },
    { name: 'full, light 1', look: 'light', units: false, flows: 'ATests' },
    { name: 'full, light 2', look: 'light', units: false, flows: 'BTests CTests' },
    { name: 'full, dark 1', look: 'dark', units: false, flows: 'ATests' },
    { name: 'full, dark 2', look: 'dark', units: false, flows: 'BTests CTests' },
  ])
})

test('a scoped run in two looks has its units once', () => {
  const plan = { scope: 'scoped', tests: ['ATests', 'BTests/testA'] }
  const flows = 'ATests BTests/testA'
  assert.deepEqual(planLooks(plan, { looks: ['light', 'dark'], files: {}, machines: 3 }), [
    { name: 'scoped, light', look: 'light', units: true, flows },
    { name: 'scoped, dark', look: 'dark', units: false, flows },
  ])
})

test('a scoped run is one Mac with the units and the tests it owes', () => {
  const tests = ['AUITests', 'BUITests/testA']
  assert.deepEqual(
    planParts({ scope: 'scoped', tests }, { target: 'App', files: {}, machines: 3 }),
    [
      {
        name: 'scoped',
        units: true,
        flows: '-only-testing:App/AUITests -only-testing:App/BUITests/testA',
      },
    ],
  )
})

/** Git as `nearestBase` asks it: each branch's merge base with HEAD, and how far under HEAD it is. */
function fakeGit(bases, distances) {
  return (command, ...rest) => {
    if (command === 'rev-parse') return 'head'
    if (command === 'for-each-ref') return bases[rest[0].replace('refs/remotes/', '')] ?? ''
    if (command === 'merge-base' && rest[0] === '--is-ancestor') {
      if (rest[1] in distances) return ''
      throw new Error('not an ancestor')
    }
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

test('a push is compared with the last green commit, or its old head once that is gone', () => {
  const run = fakeGit({ 'origin/owner': 'head' }, { green: 9, before: 1, head: 0 })
  assert.equal(changeBase(['green', 'before'], 'owner', run), 'green')
  assert.equal(changeBase(['dropped', 'before'], 'owner', run), 'before')
})

test('a push whose old commits are all gone has nothing to compare with', () => {
  const run = fakeGit({ 'origin/owner': 'head' }, { head: 0 })
  assert.equal(changeBase(['dropped', '0000000'], 'owner', run), null)
})

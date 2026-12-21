import assert from 'node:assert/strict'
import { test } from 'node:test'

import { planFlows } from './native-ci-plan.mjs'

const ALL = ['BlockFlowUITests', 'DailyFlowUITests', 'PickerFlowUITests', 'AwayCardFlowUITests', 'TypingFlowUITests']
const FILES = {
  'PickerFlowUITests.swift': ['PickerFlowUITests', 'AwayCardFlowUITests'],
  'DailyFlowUITests.swift': ['DailyFlowUITests'],
}
const SMOKE = ['BlockFlowUITests', 'DailyFlowUITests', 'TypingFlowUITests']

function plan(overrides) {
  return planFlows({
    owner: false,
    full: false,
    message: 'fix: something',
    changed: [],
    asked: '',
    classesIn: (file) => FILES[file.split('/').pop()] ?? [],
    known: ALL,
    smoke: SMOKE,
    ...overrides,
  })
}

test('an owner branch always runs the full pass, whatever else it is told', () => {
  assert.deepEqual(plan({ owner: true, asked: 'PickerFlowUITests' }), { full: true, flows: [] })
})

test('a feature branch runs the smoke flows and the flows it changed', () => {
  assert.deepEqual(plan({ changed: ['a/KoreMacUITests/PickerFlowUITests.swift', 'a/App.swift'] }), {
    full: false,
    flows: ['AwayCardFlowUITests', 'BlockFlowUITests', 'DailyFlowUITests', 'PickerFlowUITests', 'TypingFlowUITests'],
  })
})

test('a feature branch gets the full pass by input or by [full] in the commit', () => {
  assert.equal(plan({ full: true }).full, true)
  assert.equal(plan({ message: 'fix: all of it [full]' }).full, true)
})

test('a flow asked by name joins the plan, and a misspelt one fails it', () => {
  assert.ok(plan({ asked: 'PickerFlowUITests' }).flows.includes('PickerFlowUITests'))
  assert.throws(() => plan({ asked: 'PikerFlowUITests' }), /PikerFlowUITests/)
})

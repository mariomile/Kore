import assert from 'node:assert/strict'
import { test } from 'node:test'

import { flowsShowing } from './native-flows-showing.mjs'

test('a flow shows a page when both name the same rare words', () => {
  const flows = {
    GraphFlowUITests: 'app.buttons["Zoom the graph"].tap()',
    TagFlowUITests: 'app.buttons["Rename tag"].tap()',
  }
  const sources = {
    'UI/GraphPage.swift': 'struct GraphPage { Button("Zoom the graph") GraphInk() }',
    'UI/GraphInk.swift': 'struct GraphInk { let width = 2 }',
    'UI/Lonely.swift': 'struct Lonely {}',
  }
  assert.deepEqual(flowsShowing('UI/GraphPage.swift', sources, flows), ['GraphFlowUITests'])
  assert.deepEqual(flowsShowing('UI/GraphInk.swift', sources, flows), ['GraphFlowUITests'])
  assert.equal(flowsShowing('UI/Lonely.swift', sources, flows), null)
})

test('a model that changes with its page is shown by the flows of that page', () => {
  const flows = { GraphFlowUITests: '"Zoom the graph"', TagFlowUITests: '"Rename tag"' }
  const sources = {
    'Vault/Kind.swift': 'struct Kind {}',
    'UI/GraphPage.swift': 'let kind: Kind; Button("Zoom the graph")',
    'UI/TagPage.swift': 'let kind: Kind; Button("Rename tag")',
  }
  const shown = (changed) => flowsShowing('Vault/Kind.swift', sources, flows, changed)
  assert.deepEqual(shown([]), ['GraphFlowUITests', 'TagFlowUITests'])
  assert.deepEqual(shown(['Vault/Kind.swift', 'UI/TagPage.swift']), ['TagFlowUITests'])
})

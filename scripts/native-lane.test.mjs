import assert from 'node:assert/strict'
import { test } from 'node:test'

import { chooseLane, flowsShowing, passedTests } from './native-lane.mjs'

const files = {
  'DailyFlowUITests.swift': { DailyFlowUITests: ['testWrite', 'testSave'] },
  'GraphFlowUITests.swift': { GraphFlowUITests: ['testOpens', 'testZooms'] },
  'TagFlowUITests.swift': { TagFlowUITests: ['testRename'] },
}
const everything = new Set([
  'DailyFlowUITests/testWrite',
  'DailyFlowUITests/testSave',
  'GraphFlowUITests/testOpens',
  'GraphFlowUITests/testZooms',
  'TagFlowUITests/testRename',
])

function change(path, { lines = ['let width = 12'], source = '' } = {}) {
  return { path, lines, source }
}

function lane(overrides) {
  return chooseLane({
    changes: [],
    passed: everything,
    files,
    smoke: ['DailyFlowUITests'],
    showing: () => [],
    ...overrides,
  })
}

test('a small change on a page owes the smoke flows and the ones that show it', () => {
  const answer = lane({
    changes: [change('apps/macos-native/KoreMac/UI/GraphPage.swift')],
    showing: () => ['GraphFlowUITests'],
  })
  assert.equal(answer.full, false)
  assert.deepEqual(answer.tests, ['DailyFlowUITests', 'GraphFlowUITests'])
})

test('what the full pass never saw green is owed too', () => {
  const passed = new Set(everything)
  passed.delete('GraphFlowUITests/testZooms')
  passed.delete('TagFlowUITests/testRename')
  assert.deepEqual(lane({ passed }).tests, [
    'DailyFlowUITests',
    'GraphFlowUITests/testZooms',
    'TagFlowUITests/testRename',
  ])
})

test('a changed flow file owes its flows, though the app did not change', () => {
  const changes = [change('apps/macos-native/KoreMacUITests/TagFlowUITests.swift')]
  assert.deepEqual(lane({ changes }).tests, ['DailyFlowUITests', 'TagFlowUITests'])
})

test('the editor, sync and what writes the vault keep the full pass', () => {
  const risky = [
    change('apps/macos-native/KoreMac/Editor/MacEditor.swift'),
    change('apps/ios-native/KoreNative/EditorCore/NoteKeys.swift'),
    change('apps/ios-native/KoreNative/Sync/CloudSync.swift'),
    change('apps/ios-native/KoreNative/UI/NoteEditorTyping.swift'),
    change('apps/ios-native/KoreNative/UI/SmoothCaret.swift'),
    change('apps/ios-native/KoreNative/Vault/NoteFiles.swift', {
      source: 'try data.write(to: url)',
    }),
    change('apps/macos-native/KoreMac/UI/Field.swift', { source: 'class Field: NSTextView {}' }),
    change('apps/macos-native/KoreMac/UI/Export.swift', {
      lines: ['try files.removeItem(at: url)'],
    }),
    change('apps/macos-native/project.yml', { lines: ['    SWIFT_VERSION: 6'] }),
  ]
  for (const one of risky) {
    const answer = lane({ changes: [one], showing: () => ['GraphFlowUITests'] })
    assert.equal(answer.full, true, one.path)
    assert.match(answer.why, new RegExp(one.path.split('/').at(-1)))
  }
})

test('a big change keeps the full pass', () => {
  const lines = Array.from({ length: 401 }, () => 'Text("x")')
  assert.equal(lane({ changes: [change('KoreMac/UI/Big.swift', { lines })] }).full, true)
  const many = Array.from({ length: 13 }, (_, index) => change(`KoreMac/UI/Page${index}.swift`))
  assert.equal(lane({ changes: many }).full, true)
})

test('a version number, notes and CI files are no change of the app', () => {
  const changes = [
    change('apps/macos-native/project.yml', { lines: ["    MARKETING_VERSION: '0.3.0'"] }),
    change('apps/macos-native/CHANGELOG.md'),
    change('apps/macos-native/ci/seed-flows.py'),
  ]
  assert.deepEqual(lane({ changes }).tests, ['DailyFlowUITests'])
})

test('a page no flow shows keeps the full pass', () => {
  const answer = lane({ changes: [change('KoreMac/UI/Odd.swift')], showing: () => null })
  assert.equal(answer.full, true)
})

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

test('a log tells which flows passed, and a later red takes it back', () => {
  const log = [
    "2026-12-28T01:00:00Z Test Case '-[KoreMacUITests.TagFlowUITests testRename]' passed (3.1 seconds).",
    "Test Case '-[KoreMacUITests.GraphFlowUITests testOpens]' passed (3.1 seconds).",
    "Test Case '-[KoreMacUITests.GraphFlowUITests testOpens]' failed (3.1 seconds).",
    "Test Case '-[KoreMacUITests.GraphFlowUITests testZooms]' started.",
    "Test Case '-[KoreMacTests.TagTreeTests testSort]' passed (0.1 seconds).",
  ].join('\n')
  assert.deepEqual([...passedTests(log, 'KoreMacUITests')], ['TagFlowUITests/testRename'])
})

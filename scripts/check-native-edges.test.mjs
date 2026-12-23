import assert from 'node:assert/strict'
import { test } from 'node:test'
import { looseEdges } from './check-native-edges.mjs'

test('a panel or page that centres its overflow is named with its line', () => {
  const source =
    'body\n  .frame(width: 440)\nScrollView {\n  // Rows.\n  VStack(spacing: 0) {\n.frame(width: 680, height: 520)\n'
  assert.deepEqual(looseEdges(source), [
    { line: 2, use: 'panelWidth(_:)' },
    { line: 6, use: 'panelWidth(_:)' },
    { line: 3, use: 'PageScroll' },
  ])
})

test('a card that sets its own inset is sent to a container', () => {
  assert.deepEqual(looseEdges('.padding(MacTokens.space6)\n.panelWidth(440)'), [
    { line: 1, use: 'dialogCard, popoverCard or menuCard' },
  ])
})

test('icon slots, fields, lazy pages and held edges pass', () => {
  const source =
    '.frame(width: 24)\n.frame(width: 300, height: 32)\n.frame(maxWidth: 220)\n.frame(width: 440, alignment: .topLeading)\nScrollView { LazyVStack {\nPageScroll { VStack {\n.panelWidth(440)'
  assert.deepEqual(looseEdges(source), [])
})

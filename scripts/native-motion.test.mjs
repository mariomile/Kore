import assert from 'node:assert/strict'
import { test } from 'node:test'
import { animations, costly, judge } from './native-motion.mjs'

const rules = (source) => costly(source).map(({ rule, line }) => `${rule}:${line}`)

test('a blur is costly, at rest or not', () => {
  assert.deepEqual(rules('Text(a)\n  .blur(radius: open ? 4 : 0)'), ['blur:2'])
  assert.deepEqual(rules('.transition(.blurReplace)'), ['blur:1'])
})

test('a shadow that changes is costly, one that stays is not', () => {
  assert.deepEqual(rules('.shadow(color: .black.opacity(0.1), radius: 8, y: 2)'), [])
  assert.deepEqual(rules('.shadow(color: .black.opacity(0.1),\n radius: hovering ? 14 : 0)'), [
    'shadow:1',
  ])
  assert.deepEqual(rules('let fade = CABasicAnimation(keyPath: "shadowOpacity")'), ['shadow:1'])
  assert.deepEqual(rules('card.layer.shadowOpacity = 0.2'), [])
  assert.deepEqual(
    rules('UIView.animate(withDuration: 0.2) {\n card.layer.shadowOpacity = 0.2\n}'),
    ['shadow:1'],
  )
  assert.deepEqual(
    rules('NSAnimationContext.runAnimationGroup { context in\n card.layer?.shadowRadius = 2\n}'),
    ['shadow:1'],
  )
})

test('a size that opens is costly, one the content decides is not', () => {
  assert.deepEqual(rules('.frame(height: open ? nil : 0)'), ['size:1'])
  assert.deepEqual(rules('.frame(minHeight: detail == nil ? 44 : 60)'), [])
  assert.deepEqual(rules('.frame(height: detail == nil ? 44 : 60)'), [])
  assert.deepEqual(rules('.frame(maxWidth: wide ? .infinity : nil, minHeight: 36)'), [])
  assert.deepEqual(rules('UIView.animate(withDuration: 0.2) { self.view.layoutIfNeeded() }'), [
    'size:1',
  ])
  assert.deepEqual(rules('.frame(height: 40 * progress)'), ['size:1'])
  assert.deepEqual(rules('.frame(maxWidth: open ? 300 : 40)'), ['size:1'])
})

test('only what the call animates counts, in arguments or after them', () => {
  assert.deepEqual(
    rules(
      'UIView.animate(withDuration: 0.2, animations: { a.alpha = 0 })\n}\nfunc fit() { view.layoutIfNeeded() }',
    ),
    [],
  )
  assert.deepEqual(
    rules(
      'UIView.animate(withDuration: 0.2) { a.alpha = 0 } completion: { _ in view.layoutIfNeeded() }',
    ),
    ['size:1'],
  )
  assert.deepEqual(
    rules('UIView.transition(with: view, duration: 0.2, animations: { view.layoutIfNeeded() })'),
    ['size:1'],
  )
})

test('position, scale and opacity pass', () => {
  assert.deepEqual(
    rules('.offset(y: open ? 0 : 8).scaleEffect(open ? 1 : 0.9).opacity(open ? 1 : 0)'),
    [],
  )
})

test('a comment is not code', () => {
  assert.deepEqual(rules('// was .blur(radius: 4)\n/* .blur(radius: 2) */'), [])
  assert.deepEqual(
    animations('// withAnimation here\nwithAnimation(.koreSnappy) { open = true }'),
    [{ line: 2, text: 'withAnimation(.koreSnappy) { open = true }' }],
  )
})

test('the allowances only shrink', () => {
  const found = [
    { rule: 'blur', file: 'UI/Glow.swift', line: 3 },
    { rule: 'blur', file: 'UI/Glow.swift', line: 9 },
  ]
  assert.deepEqual(judge(found, { 'blur UI/Glow.swift': { count: 2, why: '' } }), [])
  assert.match(
    judge(found, { 'blur UI/Glow.swift': { count: 1, why: '' } })[0],
    /2 at lines 3, 9, 1 allowed/,
  )
  assert.match(
    judge(found, { 'blur UI/Glow.swift': { count: 3, why: '' } })[0],
    /Lower the allowance to 2/,
  )
  assert.match(
    judge([], { 'size UI/Gone.swift': { count: 1, why: '' } })[0],
    /Lower the allowance to 0/,
  )
})

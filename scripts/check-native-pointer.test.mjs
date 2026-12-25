import assert from 'node:assert/strict'
import { test } from 'node:test'
import { deafHovers, repaired, solidDrawings } from './check-native-pointer.mjs'

test('a hairline laid over a control is found, however the overlay is written', () => {
  const source = [
    '.overlay(Capsule().strokeBorder(border, lineWidth: 1))',
    '.overlay(alignment: .leading) { Rectangle().fill(border).frame(width: 1) }',
    '.overlay { if focused { RoundedRectangle(cornerRadius: 8).strokeBorder(accent, lineWidth: 2) } }',
  ].join('\n')
  assert.deepEqual(solidDrawings(source), [1, 2, 3])
})

test('a decoration, a drawing that lets hits through and a control pass', () => {
  const source = [
    '.decoration(Capsule().strokeBorder(border, lineWidth: 1))',
    '.overlay(Capsule().strokeBorder(border).allowsHitTesting(false))',
    '.overlay { Button("Close") { close() }.background(Circle().fill(surface)) }',
    '// .overlay(Capsule().strokeBorder(border)) took the click',
  ].join('\n')
  assert.deepEqual(solidDrawings(source), [])
})

test("SwiftUI's own hover is found in a page and passes in the window's own parts", () => {
  const source = 'row\n    .onHover { hovering = $0 }'
  assert.deepEqual(deafHovers('apps/macos-native/KoreMac/UI/CanvasSelection.swift', source), [2])
  assert.deepEqual(deafHovers('apps/macos-native/KoreMac/UI/Sidebar.swift', source), [])
  assert.deepEqual(
    deafHovers(
      'apps/macos-native/KoreMac/UI/CanvasSelection.swift',
      'row.onPointer { hovering = $0 }',
    ),
    [],
  )
})

test('a repair leaves nothing to find and touches nothing else', () => {
  const file = 'apps/macos-native/KoreMac/UI/CanvasSelection.swift'
  const source = [
    'bar.overlay(Capsule().strokeBorder(border))',
    '    .overlay(Capsule().strokeBorder(border).allowsHitTesting(false))',
    '    .onHover { hovering = $0 }',
  ].join('\n')
  assert.equal(
    repaired(file, source),
    [
      'bar.decoration(Capsule().strokeBorder(border))',
      '    .overlay(Capsule().strokeBorder(border).allowsHitTesting(false))',
      '    .onPointer { hovering = $0 }',
    ].join('\n'),
  )
})

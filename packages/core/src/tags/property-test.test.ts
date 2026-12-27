import { describe, expect, it } from 'vitest'
import type { Scalar } from './properties'
import { lastName, meets, type PropertyTest } from './property-test'

function any(...values: Scalar[]): PropertyTest {
  return { kind: 'any', values }
}

function range(from: Scalar | null, to: Scalar | null = null): PropertyTest {
  return { kind: 'range', from, to }
}

describe('what a property must hold', () => {
  it.each<[held: unknown, test: PropertyTest, expected: boolean]>([
    ['Open', any('open'), true],
    [['paused', 'late'], any('open', 'late'), true],
    ['Open', any('ope'), false],
    [77, any('77'), true],
    [false, any(false), true],
    [undefined, any(false), false],
    // A link and the note's name or path are one value.
    ['[[People/Ada Rossi|Ada]]', any('Ada Rossi'), true],
    ['[[Ada Rossi]]', any('People/Ada Rossi.md'), true],
    ['[[Ada Rossi#Bio|her]]', any('[[ada rossi]]'), true],
    ['[[People/Ada Rossi]]', any('Clients/Ada Rossi'), false],
    ['Ada', any('People/Ada'), false],
    ['C#', any('C'), false],
    // Numbers are not compared as words are.
    [120, range(50), true],
    [6, range('50'), false],
    ['120', range('50'), true],
    ['40 eur', range(30, 50), true],
    ['soon', range(1), false],
    ['2026-12-20T10:00', range('2026-12-11', '2026-12-20'), true],
    ['2026-12-10', range('2026-12-11'), false],
    ['120 eur', range('50'), true],
    // What is no date is neither before nor after one.
    ['TBD', range('2026-01-01'), false],
    ['TBD', range(null, '2026-12-31'), false],
    ['[[2026-06-01]]', range('2026-01-01', '2026-12-31'), true],
    ['[[daily/2025-06-01|then]]', range('2026-01-01'), false],
    // Without ends, any value will do.
    ['x', range(null), true],
    [null, range(null), false],
    ['', range(null), false],
    [[], range(null), false],
  ])('%j, %j: %s', (held, test, expected) => {
    expect(meets({ Field: held }, [{ key: 'field', test }])).toBe(expected)
  })

  it('has to meet every one', () => {
    const conditions = [
      { key: 'a', test: any(1) },
      { key: 'b', test: any(2) },
    ]
    expect(meets({ a: 1, b: 2 }, conditions)).toBe(true)
    expect(meets({ a: 1 }, conditions)).toBe(false)
  })

  it('has a last name', () => {
    expect(['[[a/Ada#Bio|x]]', 'a/Ada.md', 'Ada'].map(lastName)).toEqual(['Ada', 'Ada', 'Ada'])
  })
})

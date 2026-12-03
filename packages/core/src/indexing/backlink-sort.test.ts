import { describe, expect, it } from 'vitest'
import { pickBacklinkSort } from './backlink-sort'

describe('pickBacklinkSort', () => {
  it('flips the active field and starts another field in its natural direction', () => {
    expect(pickBacklinkSort('date-desc', 'date')).toBe('date-asc')
    expect(pickBacklinkSort('date-asc', 'date')).toBe('date-desc')
    expect(pickBacklinkSort('date-asc', 'title')).toBe('title-asc')
    expect(pickBacklinkSort('title-desc', 'mentions')).toBe('mentions-desc')
  })
})

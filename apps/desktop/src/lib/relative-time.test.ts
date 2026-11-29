import { describe, expect, it } from 'vitest'
import { formatAgo } from './relative-time'

describe('formatAgo', () => {
  const now = Date.UTC(2026, 10, 29, 12)

  it.each([
    [10_000, 'just now'],
    [5 * 60_000, '5 minutes ago'],
    [3 * 3_600_000, '3 hours ago'],
    [24 * 3_600_000, 'yesterday'],
    [3 * 24 * 3_600_000, '3 days ago'],
    [14 * 24 * 3_600_000, '2 weeks ago'],
  ])('reads %i ms ago as %s', (ago, words) => {
    expect(formatAgo(now - ago, now)).toBe(words)
  })
})

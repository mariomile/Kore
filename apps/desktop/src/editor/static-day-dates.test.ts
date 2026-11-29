import { describe, expect, it } from 'vitest'
import { withDateLinks } from './static-day-dates'

describe('withDateLinks', () => {
  it.each([
    ['a date in a line', 'call on 2026-11-24 ok\n', 'call on [[2026-11-24]] ok\n'],
    ['a heading that is a date', '# 2026-11-19\n\n- a\n', '# [[2026-11-19]]\n\n- a\n'],
    [
      'dates in bullets',
      '- one 2026-11-01\n  - two (2026-11-02)\n',
      '- one [[2026-11-01]]\n  - two ([[2026-11-02]])\n',
    ],
  ])('links %s, as the editor chips it', (_, body, linked) => {
    expect(withDateLinks(body)).toBe(linked)
  })

  it.each([
    ['no date', 'plain writing\n'],
    ['a date link', 'see [[2026-11-24]]\n'],
    ['a date in code', 'run `2026-11-25`\n'],
    ['a date in a link', 'read [notes of 2026-11-24](https://example.com/a)\n'],
    [
      'a timestamp, a path and a label',
      'at 2026-11-24T09:00 in daily/2026-11-24.md, 2026-11-18: done\n',
    ],
    ['a date in a tag', 'tagged #2026-11-24\n'],
    ['an emphasized date', 'call on _2026-11-24_ and **2026-11-25**\n'],
  ])('leaves %s alone', (_, body) => {
    expect(withDateLinks(body)).toBe(body)
  })

  it('gives up on a date whose link brackets would merge with brackets around it', () => {
    expect(withDateLinks('see [2026-11-24]\n')).toBeNull()
  })
})

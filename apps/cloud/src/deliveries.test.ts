import { expect, it } from 'vitest'
import { deliveries } from './deliveries'

it('times what an agent wrote within a day, not the user, an import or a deletion', () => {
  const now = Date.UTC(2026, 0, 2)
  const change = (author: string | null, ago: number, source: string | null = 'A') => ({
    author,
    source,
    updatedAt: new Date(now - ago).toISOString(),
  })
  const taken = [
    change('Grok', 2000),
    change(null, 1000),
    change('Readwise', 1000),
    change('Grok', 90_000_000),
    change('Grok', 1000, null),
  ]
  expect(deliveries(taken, now)).toEqual([{ kind: 'delivery', ms: 2000 }])
})

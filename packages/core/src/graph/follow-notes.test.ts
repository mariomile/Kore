import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { z } from 'zod'
import { notesToFollow } from './follow-notes'

const casesSchema = z.array(
  z.object({
    name: z.string(),
    center: z.string(),
    notes: z.array(
      z.object({
        path: z.string(),
        type: z.string().nullable(),
        updated: z.number(),
        daily: z.boolean().default(false),
        replaced: z.boolean().default(false),
      }),
    ),
    edges: z.array(z.object({ from: z.string(), to: z.string(), relation: z.string().nullable() })),
    follow: z.array(z.object({ path: z.string(), why: z.string() })),
  }),
)

/** Shared with the CLI and the Native apps, so every agent is sent to the same notes. */
const cases = casesSchema.parse(
  JSON.parse(
    readFileSync(new URL('../../../../fixtures/follow-parity.json', import.meta.url), 'utf8'),
  ),
)

describe('notesToFollow', () => {
  it.each(cases)('$name', ({ center, notes, edges, follow }) => {
    expect(notesToFollow(center, notes, edges)).toEqual(follow)
  })
})

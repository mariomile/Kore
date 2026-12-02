import { describe, expect, it } from 'vitest'
import { z } from 'zod'

import vectors from './session-vectors.json'
import { implicitSessions } from './sessions'

/** `session-vectors.json` is a verbatim copy of cyber-brain's `tests/session-vectors.json`. */
const vectorSchema = z.object({
  cases: z.array(
    z.object({
      name: z.string(),
      input: z.object({
        runs: z.array(z.string()),
        episodes: z.array(z.object({ path: z.string(), text: z.string() })).optional(),
        gapMin: z.number().optional(),
      }),
      expected: z.unknown(),
    }),
  ),
})

describe('implicitSessions', () => {
  it('matches the kit’s shared vectors', () => {
    const { cases } = vectorSchema.parse(vectors)
    expect(cases.length).toBeGreaterThanOrEqual(4)
    for (const testCase of cases) {
      expect(implicitSessions(testCase.input), testCase.name).toEqual(testCase.expected)
    }
  })
})

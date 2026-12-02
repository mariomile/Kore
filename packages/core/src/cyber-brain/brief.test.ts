import { describe, expect, it } from 'vitest'
import { z } from 'zod'

import { buildBrief, factsInNote } from './brief'
import vectors from './brief-vectors.json'

/** `brief-vectors.json` is a verbatim copy of cyber-brain's `tests/brief-vectors.json`. */
const vectorSchema = z.object({
  cases: z.array(
    z.object({
      name: z.string(),
      input: z.object({
        today: z.string(),
        agent: z.string().optional(),
        topic: z.string().optional(),
        budget: z.number().optional(),
        now: z.string().optional(),
        user: z.string().optional(),
        loops: z.string().optional(),
        episodes: z.array(z.object({ path: z.string(), text: z.string() })).optional(),
        facts: z
          .array(z.object({ file: z.string(), fact: z.string(), since: z.string() }))
          .optional(),
      }),
      expected: z.unknown(),
    }),
  ),
})

describe('buildBrief', () => {
  it("gives exactly the kit's brief for every shared vector", () => {
    const { cases } = vectorSchema.parse(vectors)
    expect(cases.length).toBeGreaterThanOrEqual(4)
    for (const { name, input, expected } of cases) {
      const facts = input.facts?.map((fact, index) => ({ ...fact, line: index + 1 }))
      expect(buildBrief({ ...input, facts }), name).toEqual(expected)
    }
  })
})

describe('factsInNote', () => {
  it('keeps well-formed fact lines true on the date that match every word', () => {
    const source = [
      '# Atlas',
      '- Ana leads Atlas [source: call; since: 2026-01-10]',
      '- Bo led Atlas [source: call; since: 2025-01-01; until: 2026-01-10]',
      '- Atlas moves to May [since: 2026-02-01; source: call]',
      '- Nothing to do with it [source: chat; since: 2026-01-01]',
    ].join('\n')
    expect(factsInNote('Projects/Atlas.md', source, 'ana', '2026-03-01')).toEqual([
      { file: 'Projects/Atlas.md', line: 2, fact: 'Ana leads Atlas', since: '2026-01-10' },
    ])
    expect(
      factsInNote('Projects/Atlas.md', source, 'atlas', '2026-03-01').map((fact) => fact.fact),
    ).toEqual(['Ana leads Atlas', 'Nothing to do with it'])
  })
})

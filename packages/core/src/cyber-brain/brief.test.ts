import { describe, expect, it } from 'vitest'
import { z } from 'zod'

import { buildBrief } from './brief'
import vectors from './brief-vectors.json'
import { isPrivateText } from './memory-notes'
import { onTopic, topicWords } from './topic'

const notesSchema = z.array(z.strictObject({ path: z.string(), text: z.string() })).optional()

const partialSchema = z
  .strictObject({
    today: z.string(),
    agent: z.string(),
    topic: z.string(),
    budget: z.number(),
    system: z.string(),
    episodesPath: z.string(),
    now: z.string(),
    user: z.string(),
    loops: z.string(),
    episodes: notesSchema,
    decisions: notesSchema,
    factNotes: notesSchema,
    notes: z.array(
      z.strictObject({
        path: z.string(),
        changed: z.string(),
        partial: z.boolean().optional(),
      }),
    ),
  })
  .partial()
const inputSchema = partialSchema.required({ today: true })

/** `brief-vectors.json` is a verbatim copy of cyber-brain's `tests/brief-vectors.json`. */
const { vaults, cases, topics, frontmatters } = z
  .object({
    vaults: z.record(z.string(), partialSchema),
    cases: z.array(
      z.object({
        name: z.string(),
        vault: z.string().optional(),
        input: partialSchema,
        expected: z.unknown(),
      }),
    ),
    topics: z.array(z.object({ topic: z.string(), text: z.string(), isOnTopic: z.boolean() })),
    frontmatters: z.array(z.object({ frontmatter: z.string(), isPrivate: z.boolean() })),
  })
  .parse(vectors)

/** A case takes what its input leaves out from its vault. */
const inputs = cases.map(({ name, vault, input, expected }) => {
  const shared = vault === undefined ? {} : vaults[vault]
  return { name, input: inputSchema.parse({ ...shared, ...input }), expected }
})

describe('buildBrief', () => {
  it.each(inputs)("gives exactly the kit's brief: $name", ({ input, expected }) => {
    expect(buildBrief(input)).toEqual(expected)
  })

  it.each([40, 80, 120, 200, 400, 2000, 8000])(
    'stays inside %d tokens, with no private note nor closed loop',
    (budget) => {
      for (const { input } of inputs) {
        const { text, tokens } = buildBrief({ ...input, budget })
        expect(tokens).toBeLessThanOrEqual(budget)
        expect(text).not.toMatch(/Private word|loop-old-customers/)
      }
    },
  )
})

describe('the rules shared with the kit', () => {
  it.each(topics)('$text, on "$topic": $isOnTopic', ({ topic, text, isOnTopic }) => {
    const found = onTopic([text], (item) => item, topicWords(topic))
    expect(found.length > 0).toBe(isOnTopic)
  })

  it.each(frontmatters.filter(({ isPrivate }) => !isPrivate))(
    'keep a note out only when the kit does: $frontmatter',
    ({ frontmatter }) => {
      expect(isPrivateText(`---\n${frontmatter}\n---\n# Note\n`)).toBe(false)
    },
  )
})

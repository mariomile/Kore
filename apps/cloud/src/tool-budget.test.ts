import { expect, it } from 'vitest'
import { INSTRUCTIONS, toolsFor } from './tools'

/**
 * Every session of every agent pays for these before it does anything. The
 * limits only go down: a new tool makes room by shortening the others.
 */
const TOOL_LIST_CHARACTERS = 21_000
/** Clients cut a server's instructions at about 2,000 characters. */
const INSTRUCTIONS_CHARACTERS = 1_600

it('keeps what every session reads first small', () => {
  const tools = toolsFor({ agent: 'Ada', canWrite: true }, true)
  const characters = tools.reduce(
    (sum, { description, inputSchema }) =>
      sum + description.length + JSON.stringify(inputSchema).length,
    0,
  )
  expect(characters).toBeLessThanOrEqual(TOOL_LIST_CHARACTERS)
  expect(INSTRUCTIONS.length).toBeLessThanOrEqual(INSTRUCTIONS_CHARACTERS)
})

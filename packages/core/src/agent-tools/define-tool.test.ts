import { expect, it } from 'vitest'
import { z } from 'zod'
import { type AgentTool, defineTool } from './define-tool'

const tool: AgentTool<string[], string> = defineTool({
  name: 'note_down',
  description: 'Writes a line.',
  input: {
    line: z.string().min(2).describe('The line'),
    range: z.strictObject({ from: z.string().optional() }).optional(),
    times: z.int().min(1).optional().describe('Default 1'),
    day: z.iso.date().optional().describe('YYYY-MM-DD'),
  },
  writes: true,
  run: async (lines, { line, times = 1 }, caller) => {
    lines.push(...Array.from({ length: times }, () => `${caller}: ${line}`))
  },
})

it('shows its arguments as a JSON Schema with nothing that only a refusal needs', () => {
  expect(tool.inputSchema).toEqual({
    type: 'object',
    properties: {
      line: { type: 'string', minLength: 2, description: 'The line' },
      range: { type: 'object', properties: { from: { type: 'string' } } },
      times: { type: 'integer', description: 'Default 1' },
      day: { type: 'string', description: 'YYYY-MM-DD' },
    },
    required: ['line'],
  })
})

it('runs with what it reads', async () => {
  const lines: string[] = []
  await tool.run(lines, { line: 'Tea', times: 2 }, 'Ada')
  expect(lines).toEqual(['Ada: Tea', 'Ada: Tea'])
})

it.each([
  [{ line: 'Tea', time: 2 }, '`time` is not an argument of note_down'],
  [{ line: 'Tea', range: { form: 'a' } }, '`range`: Unrecognized key: "form"'],
  [{ times: 1 }, '`line`: is required'],
  [{ line: 'Tea', times: 0, why: '' }, /^`times`: .*; `why` is not an argument of note_down$/],
  ['Tea', /^`arguments`: /],
])('refuses %j before it runs, with every problem by name', async (args, message) => {
  const lines: string[] = []
  expect(() => tool.check(args)).toThrow(message)
  await expect(tool.run(lines, args, 'Ada')).rejects.toThrow(message)
  expect(lines).toEqual([])
})

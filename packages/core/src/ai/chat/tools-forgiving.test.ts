import { describe, expect, it, vi } from 'vitest'
import { z } from 'zod'
import type { BrainCommand, BrainResult } from '../../cyber-brain/script'
import { inputIssues } from './host-tools'
import { buildMemoryTools, decisionSummary } from './memory-tools'
import { listCollectionInput, listRecentNotesInput, searchNotesInput } from './tools-io'

/**
 * The tools forgive the model where a refusal would only cost a retry: a
 * row count past the ceiling is clamped, and a decision without its
 * one-line description borrows the decision's first line.
 */

describe('row limits', () => {
  it('clamps a count past the ceiling instead of refusing it', () => {
    expect(listCollectionInput.parse({ tag: 'project', limit: 500 }).limit).toBe(100)
    expect(searchNotesInput.parse({ query: 'atlas', limit: 99 }).limit).toBe(20)
    expect(listRecentNotesInput.parse({ limit: 50 }).limit).toBe(20)
  })

  it('lifts a count under one and rounds a fraction', () => {
    expect(listCollectionInput.parse({ tag: 'project', limit: 0 }).limit).toBe(1)
    expect(listCollectionInput.parse({ tag: 'project', limit: 12.6 }).limit).toBe(13)
  })

  it('leaves a missing count to the tool default', () => {
    expect(listCollectionInput.parse({ tag: 'project' }).limit).toBeUndefined()
  })

  it('still tells the model the ceiling', () => {
    const schema = z.toJSONSchema(listCollectionInput, { io: 'input' }) as unknown as {
      properties: { limit: { description: string } }
    }
    expect(schema.properties.limit.description).toContain('at most 100')
  })
})

describe('record_decision', () => {
  it('derives the description from the decision when the model gave none', async () => {
    const memoryWriteFn = vi.fn(
      async (_command: BrainCommand): Promise<BrainResult> => ({
        ok: true,
        output: 'kept',
        commit: 'abc123',
      }),
    )
    const tools = buildMemoryTools({ memoryWriteFn })
    await tools.record_decision.execute?.(
      {
        title: 'One Captoo project',
        decision: 'Keep Captoo.io as the only Project\nThe rest stay notes.',
      },
      { toolCallId: 'call-1', messages: [], context: {} },
    )
    expect(memoryWriteFn).toHaveBeenCalledWith({
      kind: 'decision',
      title: 'One Captoo project',
      description: 'Keep Captoo.io as the only Project',
      decision: 'Keep Captoo.io as the only Project\nThe rest stay notes.',
    })
  })

  it('cuts a long first line at a word', () => {
    const summary = decisionSummary(`${'word '.repeat(40)}end`)
    expect(summary.length).toBeLessThanOrEqual(121)
    expect(summary.endsWith('word…')).toBe(true)
  })
})

describe('inputIssues', () => {
  it('reads a schema failure as one line, not issue JSON', () => {
    const checked = z
      .object({ limit: z.number().max(5), title: z.string() })
      .safeParse({ limit: 9 })
    expect(checked.success).toBe(false)
    expect(inputIssues(checked.error)).toBe(
      'limit: Too big: expected number to be <=5; title: Invalid input: expected string, received undefined',
    )
  })

  it('falls back to the error message for anything else', () => {
    expect(inputIssues(new Error('boom'))).toBe('boom')
  })
})

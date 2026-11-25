import { describe, expect, it } from 'vitest'
import { z } from 'zod'
import { chatGptPlanFetch } from './chatgpt-plan-fetch'

describe('chatGptPlanFetch', () => {
  it('forces store/stream off-limits fields out and answers a one-shot call with the final response', async () => {
    const sent: Record<string, unknown>[] = []
    const fetchFn = chatGptPlanFetch(async (_input, init) => {
      sent.push(z.record(z.string(), z.unknown()).parse(JSON.parse(String(init?.body))))
      const done = { type: 'response.completed', response: { id: 'resp_1', output: [] } }
      return new Response(`event: response.completed\ndata: ${JSON.stringify(done)}\n\n`)
    })

    const response = await fetchFn('https://api.openai.com/v1/responses', {
      method: 'POST',
      body: JSON.stringify({
        model: 'gpt-5.6-sol',
        temperature: 0.2,
        max_output_tokens: 100,
        input: [
          { role: 'system', content: 'Be brief.' },
          { role: 'user', content: 'Hi' },
        ],
      }),
    })

    expect(sent[0]).toEqual({
      model: 'gpt-5.6-sol',
      store: false,
      stream: true,
      input: [
        { role: 'developer', content: 'Be brief.' },
        { role: 'user', content: 'Hi' },
      ],
    })
    expect(await response.json()).toEqual({ id: 'resp_1', output: [] })
  })
})

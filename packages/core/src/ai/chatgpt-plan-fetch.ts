import { z } from 'zod'

/**
 * The Responses API contract for plan-billed calls (Sign in with ChatGPT,
 * preview limitations): `store: false` and `stream: true` on every request,
 * no `system` role items, and a list of request fields the route rejects.
 * The AI SDK's OpenAI provider doesn't know these rules, so this fetch
 * rewrites its `/responses` requests on the way out. A one-shot call the SDK
 * made without streaming is streamed anyway and answered with the final
 * `response.completed` object, which is exactly the JSON it expected.
 * https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
 */

/** Request fields the plan route refuses; dropped before sending. */
const UNSUPPORTED_FIELDS = [
  'background',
  'conversation',
  'max_output_tokens',
  'max_tool_calls',
  'metadata',
  'moderation',
  'multi_agent',
  'previous_response_id',
  'prompt',
  'prompt_cache_retention',
  'safety_identifier',
  'temperature',
  'top_logprobs',
  'top_p',
  'truncation',
  'user',
] as const

const bodySchema = z.record(z.string(), z.unknown())

const completedEventSchema = z.object({
  type: z.literal('response.completed'),
  response: z.unknown(),
})

/** `input` with explicit system items turned into developer items. */
function withoutSystemRole(input: unknown): unknown {
  if (!Array.isArray(input)) {
    return input
  }
  return input.map((item: unknown) => {
    const parsed = z
      .object({ role: z.literal('system') })
      .passthrough()
      .safeParse(item)
    return parsed.success ? { ...parsed.data, role: 'developer' } : item
  })
}

/** The request body the plan route accepts. */
export function planRequestBody(body: Record<string, unknown>): Record<string, unknown> {
  const rewritten: Record<string, unknown> = { ...body, store: false, stream: true }
  for (const field of UNSUPPORTED_FIELDS) {
    delete rewritten[field]
  }
  rewritten.input = withoutSystemRole(body.input)
  return rewritten
}

/** The `response` of the stream's `response.completed` event, if any. */
export function completedResponse(eventStream: string): unknown {
  for (const line of eventStream.split('\n')) {
    if (!line.startsWith('data:')) {
      continue
    }
    try {
      const parsed = completedEventSchema.safeParse(JSON.parse(line.slice(5).trim()))
      if (parsed.success) {
        return parsed.data.response
      }
    } catch {
      // Not JSON (`[DONE]` or a keep-alive): keep reading.
    }
  }
  return undefined
}

function requestUrl(input: RequestInfo | URL): string {
  if (input instanceof Request) {
    return input.url
  }
  return input instanceof URL ? input.href : input
}

/** Wrap `fetchFn` so `/responses` calls follow the plan route's rules. */
export function chatGptPlanFetch(fetchFn: typeof fetch): typeof fetch {
  return async (input, init) => {
    if (!requestUrl(input).endsWith('/responses') || typeof init?.body !== 'string') {
      return await fetchFn(input, init)
    }
    const parsed = bodySchema.safeParse(JSON.parse(init.body))
    if (!parsed.success) {
      return await fetchFn(input, init)
    }
    const wantedStream = parsed.data.stream === true
    const response = await fetchFn(input, {
      ...init,
      body: JSON.stringify(planRequestBody(parsed.data)),
    })
    if (wantedStream || !response.ok) {
      return response
    }
    const final = completedResponse(await response.text())
    if (final === undefined) {
      return new Response(
        JSON.stringify({ error: { message: 'ChatGPT ended the reply early.' } }),
        {
          status: 502,
          headers: { 'Content-Type': 'application/json' },
        },
      )
    }
    return new Response(JSON.stringify(final), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    })
  }
}

import { z } from 'zod'
import { type CallRecord, CallTrace, type OperationRecord } from './call-trace'
import { OWNER, type Caller } from './caller'
import { cyberBrainSystemPath } from './cyber-brain-vault'
import { ICON_DATA_URI } from './icon'
import type { NoteStore } from './store'
import { operationId } from './operations'
import { ALLOWANCE_SPENT, describeFailure, isAllowanceSpent } from './d1-errors'
import { INSTRUCTIONS, toolsFor, callTool } from './tools'

/**
 * Kore Cloud's MCP endpoint: JSON-RPC over plain HTTP POST, one response per
 * request and no session state, so any Worker isolate can answer any call.
 * `initialize` is still answered for clients that send it.
 */

/** Protocol revisions this server speaks, newest first. */
export const PROTOCOL_VERSIONS = ['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05'] as const

/** Name, title and icon (2025-11-25 `Implementation.icons`) a client may show for this server. */
export const SERVER_INFO = {
  name: 'kore-cloud',
  title: 'Kore',
  version: '0.1.0',
  icons: [{ src: ICON_DATA_URI, mimeType: 'image/png', sizes: ['128x128'] }],
} as const

const rpcRequestSchema = z.object({
  jsonrpc: z.literal('2.0').optional(),
  id: z.union([z.string(), z.number(), z.null()]).optional(),
  method: z.string(),
  params: z.record(z.string(), z.unknown()).optional(),
})
type RpcRequest = z.infer<typeof rpcRequestSchema>

const toolCallSchema = z.object({
  name: z.string(),
  arguments: z.record(z.string(), z.unknown()).optional(),
})

/** Most calls one JSON-RPC batch may carry: each can touch D1 several times. */
export const MAX_BATCH = 10

type RpcResponse =
  | { jsonrpc: '2.0'; id: string | number | null; result: unknown }
  | { jsonrpc: '2.0'; id: string | number | null; error: { code: number; message: string } }

const PARSE_ERROR = -32700
const INVALID_REQUEST = -32600
const METHOD_NOT_FOUND = -32601
const INTERNAL_ERROR = -32603

function error(id: RpcRequest['id'], code: number, message: string): RpcResponse {
  return { jsonrpc: '2.0', id: id ?? null, error: { code, message } }
}

/** Answers `request`; only what needs the vault waits for it. */
async function answer(
  opening: Promise<NoteStore>,
  request: RpcRequest,
  caller: Caller,
  trace: CallTrace,
): Promise<RpcResponse | null> {
  const { id, method, params } = request
  const isNotification = id === undefined
  if (method.startsWith('notifications/')) {
    return null
  }
  let result: unknown
  switch (method) {
    case 'initialize': {
      const asked = params?.protocolVersion
      const protocolVersion =
        PROTOCOL_VERSIONS.find((version) => version === asked) ?? PROTOCOL_VERSIONS[0]
      result = {
        protocolVersion,
        capabilities: { tools: {} },
        serverInfo: SERVER_INFO,
        instructions: INSTRUCTIONS,
      }
      break
    }
    case 'ping':
      result = {}
      break
    case 'tools/list': {
      const cyberBrain = (await cyberBrainSystemPath(await opening)) !== null
      result = {
        tools: toolsFor(caller, cyberBrain).map(({ name, description, inputSchema, writes }) => ({
          name,
          description,
          inputSchema,
          annotations: { readOnlyHint: !writes, destructiveHint: false, idempotentHint: !writes },
        })),
      }
      break
    }
    case 'tools/call': {
      const call = toolCallSchema.safeParse(params)
      if (!call.success) {
        return error(id, INVALID_REQUEST, 'tools/call needs a name and object arguments')
      }
      const { name, arguments: args = {} } = call.data
      result = await callTool(await opening, name, args, caller, trace)
      break
    }
    default:
      return isNotification ? null : error(id, METHOD_NOT_FOUND, `Unknown method ${method}`)
  }
  return isNotification ? null : { jsonrpc: '2.0', id: id ?? null, result }
}

async function safeAnswer(
  opening: Promise<NoteStore>,
  request: unknown,
  caller: Caller,
  trace: CallTrace,
): Promise<RpcResponse | null> {
  const parsed = rpcRequestSchema.safeParse(request)
  if (!parsed.success) {
    return error(null, INVALID_REQUEST, 'Expected a JSON-RPC request object with a method')
  }
  const rpc = parsed.data
  try {
    return await answer(opening, rpc, caller, trace)
  } catch (cause) {
    const { id } = trace
    console.error('mcp: request failed', { id, method: rpc.method, cause: describeFailure(cause) })
    // A tool answers for its own failures, so whatever ends here came before any write.
    return error(
      rpc.id,
      INTERNAL_ERROR,
      `${isAllowanceSpent(cause) ? ALLOWANCE_SPENT : 'Kore Cloud could not open the vault just now. Try again.'} Nothing was written. (Request ${id})`,
    )
  }
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  })
}

/**
 * Handle one HTTP request to `/mcp` (already authenticated); `open` gives the
 * vault's store, and `afterwards` runs what the answer need not wait for.
 */
export async function handleMcp(
  request: Request,
  open: () => Promise<NoteStore>,
  afterwards: (work: Promise<unknown>) => void,
  caller: Caller = OWNER,
): Promise<Response> {
  const startedAt = Date.now()
  if (request.method !== 'POST') {
    return new Response(null, { status: 405, headers: { allow: 'POST' } })
  }
  let text: string
  let body: unknown
  try {
    text = await request.text()
    body = JSON.parse(text)
  } catch {
    return json(error(null, PARSE_ERROR, 'Body is not JSON'), 400)
  }
  if (Array.isArray(body) && body.length > MAX_BATCH) {
    return json(error(null, INVALID_REQUEST, `At most ${MAX_BATCH} calls per batch`), 400)
  }
  const opening = open()
  // Each call that needs the vault reports this itself.
  opening.catch(() => {})
  const requests: unknown[] = Array.isArray(body) ? body : [body]
  const records: (CallRecord | OperationRecord)[] = []
  const asked = Math.round(text.length / requests.length)
  const responses = (
    await Promise.all(
      requests.map(async (item) => {
        const trace = new CallTrace(operationId(), records, startedAt, asked)
        return await safeAnswer(opening, item, caller, trace)
      }),
    )
  ).filter((response) => response !== null)
  afterwards(
    opening.then(
      async (store) => await store.callStats().add(records),
      () => {},
    ),
  )
  return responses.length === 0
    ? new Response(null, { status: 202 })
    : json(Array.isArray(body) ? responses : responses[0])
}

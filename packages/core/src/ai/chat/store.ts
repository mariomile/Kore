import { z } from 'zod'
import type { ModelMessage } from 'ai'
import { db } from '../../indexing/db'
import { call } from '../../ipc/invoke'
import { tagPropertySchema } from '../../tags'
import type { AssistantPart, ChatTurn } from './transcript'
import { upgradeLegacyStep } from './agent-steps'
import { MEMORY_TOOL_NAMES } from './memory-tools'

/**
 * Chat history persistence (the durable `chat_*` tables in the graph's
 * index database). One {@link ChatTurn} persists as one `chat_messages` row;
 * its three JSON columns are validated here on read, so a corrupt row is
 * dropped with a logged error instead of wedging the whole conversation
 * (per-entry resilience, the same policy as the settings document).
 *
 * Writes go through generation-gated Rust commands like every other index
 * mutation — a save issued for one graph can never land in another's
 * history. Reads ride the ordinary read-only Kysely `db_query` bridge.
 */

/** Chat write commands return `()` from Rust, which serializes to `null`. */
const voidSchema = z.null()

/** One conversation's metadata row. */
export interface ChatConversation {
  id: string
  /** First user message, truncated; fixed at creation. */
  title: string
  createdMs: number
  updatedMs: number
}

const hitSummarySchema = z.object({ path: z.string(), title: z.string() })

/** One note's outcome in a persisted read_notes chip. */
const readNoteSummarySchema = z.object({
  path: z.string(),
  title: z.string().nullable(),
  error: z.string().nullable(),
})

const memoryActionSchema = z.enum(MEMORY_TOOL_NAMES)

const toolCallSchema = z.discriminatedUnion('tool', [
  z.object({ tool: z.literal('search'), toolCallId: z.string(), query: z.string() }),
  z.object({ tool: z.literal('read'), toolCallId: z.string(), paths: z.array(z.string()) }),
  z.object({ tool: z.literal('assets'), toolCallId: z.string(), paths: z.array(z.string()) }),
  z.object({ tool: z.literal('browse'), toolCallId: z.string(), url: z.string() }),
  z.object({ tool: z.literal('readPage'), toolCallId: z.string() }),
  z.object({ tool: z.literal('failed'), toolCallId: z.string(), name: z.string() }),
  z.object({
    tool: z.literal('memory'),
    toolCallId: z.string(),
    action: memoryActionSchema,
    label: z.string(),
  }),
  z.object({ tool: z.literal('recents'), toolCallId: z.string(), tag: z.string().nullable() }),
  z.object({
    tool: z.literal('dailies'),
    toolCallId: z.string(),
    start: z.string(),
    end: z.string(),
  }),
  z.object({ tool: z.literal('collection'), toolCallId: z.string(), tag: z.string() }),
  z.object({
    tool: z.literal('setProperty'),
    toolCallId: z.string(),
    path: z.string(),
    key: z.string(),
  }),
  z.object({ tool: z.literal('editNote'), toolCallId: z.string(), path: z.string() }),
  z.object({ tool: z.literal('tags'), toolCallId: z.string() }),
  z.object({ tool: z.literal('tagIcons'), toolCallId: z.string() }),
  z.object({ tool: z.literal('setTagIcon'), toolCallId: z.string(), tag: z.string() }),
  z.object({ tool: z.literal('setTagSchema'), toolCallId: z.string(), tag: z.string() }),
  z.object({
    tool: z.literal('setNoteType'),
    toolCallId: z.string(),
    path: z.string(),
    tag: z.string(),
  }),
])

const propertyValueSchema = z.union([
  z.string(),
  z.number(),
  z.boolean(),
  z.array(z.string()),
  z.null(),
])

const toolResultSchema = z.discriminatedUnion('tool', [
  z.object({
    tool: z.literal('search'),
    toolCallId: z.string(),
    query: z.string(),
    hits: z.array(hitSummarySchema),
  }),
  z.object({
    tool: z.literal('read'),
    toolCallId: z.string(),
    notes: z.array(readNoteSummarySchema),
  }),
  z.object({
    tool: z.literal('assets'),
    toolCallId: z.string(),
    assets: z.array(z.object({ path: z.string(), error: z.string().nullable() })),
  }),
  z.object({
    tool: z.literal('browse'),
    toolCallId: z.string(),
    url: z.string(),
    title: z.string().nullable(),
    error: z.string().nullable(),
  }),
  z.object({
    tool: z.literal('readPage'),
    toolCallId: z.string(),
    url: z.string().nullable(),
    title: z.string().nullable(),
    error: z.string().nullable(),
  }),
  z.object({
    tool: z.literal('memory'),
    toolCallId: z.string(),
    action: memoryActionSchema,
    label: z.string(),
    output: z.string().nullable(),
    error: z.string().nullable(),
  }),
  z.object({
    tool: z.literal('recents'),
    toolCallId: z.string(),
    tag: z.string().nullable(),
    notes: z.array(hitSummarySchema),
    error: z.string().nullable(),
  }),
  z.object({
    tool: z.literal('dailies'),
    toolCallId: z.string(),
    start: z.string(),
    end: z.string(),
    days: z.array(hitSummarySchema),
  }),
  z.object({
    tool: z.literal('collection'),
    toolCallId: z.string(),
    tag: z.string(),
    notes: z.array(hitSummarySchema),
    error: z.string().nullable(),
  }),
  z.object({
    tool: z.literal('setProperty'),
    toolCallId: z.string(),
    path: z.string(),
    key: z.string(),
    error: z.string().nullable(),
    value: propertyValueSchema,
    previous: propertyValueSchema.optional(),
    // Transcripts saved before property changes took a decision read as pending.
    decision: z.enum(['pending', 'accepted', 'rejected']).default('pending'),
  }),
  z.object({
    tool: z.literal('editNote'),
    toolCallId: z.string(),
    path: z.string(),
    oldText: z.string(),
    newText: z.string(),
    error: z.string().nullable(),
    decision: z.enum(['pending', 'accepted', 'rejected']),
  }),
  z.object({ tool: z.literal('tags'), toolCallId: z.string(), count: z.number() }),
  z.object({ tool: z.literal('tagIcons'), toolCallId: z.string(), count: z.number() }),
  z.object({
    tool: z.literal('setTagIcon'),
    toolCallId: z.string(),
    tag: z.string(),
    path: z.string(),
    icon: z.string().nullable(),
    previousIcon: z.string().nullable(),
    error: z.string().nullable(),
    decision: z.enum(['pending', 'accepted', 'rejected']),
  }),
  z.object({
    tool: z.literal('setTagSchema'),
    toolCallId: z.string(),
    tag: z.string(),
    path: z.string(),
    properties: z.array(tagPropertySchema),
    previousProperties: z.array(tagPropertySchema),
    renames: z.array(z.object({ from: z.string(), to: z.string() })),
    error: z.string().nullable(),
    decision: z.enum(['pending', 'accepted', 'rejected']),
  }),
  z.object({
    tool: z.literal('setNoteType'),
    toolCallId: z.string(),
    path: z.string(),
    tag: z.string(),
    remove: z.boolean(),
    error: z.string().nullable(),
    decision: z.enum(['pending', 'accepted', 'rejected']),
  }),
])

const partSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('text'), text: z.string() }),
  z.object({
    kind: z.literal('tool'),
    call: toolCallSchema,
    result: toolResultSchema.nullable(),
    error: z.string().nullable(),
  }),
  z.object({ kind: z.literal('notice'), tone: z.enum(['error', 'info']), text: z.string() }),
  z.object({ kind: z.literal('changes'), paths: z.array(z.string()) }),
  z.object({
    kind: z.literal('context'),
    notes: z.array(z.object({ path: z.string(), title: z.string(), excerpt: z.string() })),
  }),
  z.object({ kind: z.literal('steer'), text: z.string() }),
  z.object({
    kind: z.literal('thinking'),
    text: z.string(),
    durationMs: z.number().nullable(),
  }),
  z.object({
    kind: z.literal('step'),
    step: z.object({
      id: z.string(),
      tool: z.string(),
      label: z.string(),
      detail: z.string().nullable(),
      parentId: z.string().nullable(),
      kind: z.enum(['read', 'write', 'search', 'plan', 'subagent', 'mcp', 'other']),
      notePath: z.string().nullable(),
    }),
    outcome: z.object({ error: z.string().nullable(), summary: z.string().nullable() }).nullable(),
  }),
])

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null
}

/**
 * Upgrade an assistant part persisted before read_notes (Plan 10 first wave):
 * the read tool was single-note — call `{ path }`, result `{ path, title,
 * error }` — and is now a batch — call `{ paths }`, result `{ notes: [...] }`.
 * Rewrites those legacy shapes so old chat history still loads; a part already
 * in the current shape passes through untouched.
 */
function upgradeLegacyReadPart(part: unknown): unknown {
  if (!isRecord(part) || part['kind'] !== 'tool') {
    return part
  }
  const upgraded: Record<string, unknown> = { ...part }
  const rawCall = part['call']
  const rawResult = part['result']
  if (
    isRecord(rawCall) &&
    rawCall['tool'] === 'read' &&
    'path' in rawCall &&
    !('paths' in rawCall)
  ) {
    const { path, ...rest } = rawCall
    upgraded['call'] = { ...rest, paths: [path] }
  }
  if (
    isRecord(rawResult) &&
    rawResult['tool'] === 'read' &&
    'path' in rawResult &&
    !('notes' in rawResult)
  ) {
    const { path, title, error, ...rest } = rawResult
    upgraded['result'] = { ...rest, notes: [{ path, title: title ?? null, error: error ?? null }] }
  }
  // A property chip from before proposals: the tool had already written it,
  // so it reads as landed (there is nothing to apply, and no value to undo to).
  if (isRecord(rawResult) && rawResult['tool'] === 'setProperty' && !('value' in rawResult)) {
    upgraded['result'] = { ...rawResult, value: null, decision: 'accepted' }
  }
  return upgraded
}

/**
 * Upgrade an agent step persisted before steps carried `kind` and
 * `notePath` (see {@link upgradeLegacyStep}); a current step passes through.
 */
function upgradeLegacyStepPart(part: unknown): unknown {
  if (!isRecord(part) || part['kind'] !== 'step') {
    return part
  }
  const step = part['step']
  if (
    !isRecord(step) ||
    'kind' in step ||
    typeof step['tool'] !== 'string' ||
    (typeof step['detail'] !== 'string' && step['detail'] !== null)
  ) {
    return part
  }
  return {
    ...part,
    step: upgradeLegacyStep({ ...step, tool: step['tool'], detail: step['detail'] }),
  }
}

/**
 * Drop the notes automatic recall attached to turns saved before it was
 * removed: they were search hits, not context the user chose, and showing
 * them as "notes used" read as random. `[[mentions]]` stay.
 */
function upgradeLegacyContextPart(part: unknown): unknown {
  if (!isRecord(part) || part['kind'] !== 'context' || !Array.isArray(part['notes'])) {
    return part
  }
  return {
    ...part,
    notes: part['notes'].filter((note: unknown) => !isRecord(note) || note['source'] !== 'recall'),
  }
}

function upgradeLegacyPart(part: unknown): unknown {
  return upgradeLegacyContextPart(upgradeLegacyStepPart(upgradeLegacyReadPart(part)))
}

const partsSchema: z.ZodType<AssistantPart[]> = z.array(z.preprocess(upgradeLegacyPart, partSchema))

const attachmentsSchema = z.array(
  z.object({
    id: z.string(),
    name: z.string(),
    mediaType: z.string(),
    // Modern rows carry `path` (bytes on disk); legacy rows carry only the
    // inlined `dataUrl`. Either alone is a valid persisted attachment.
    dataUrl: z.string().optional(),
    path: z.string().optional(),
  }),
)

/**
 * Persisted model messages are validated by envelope only — the AI SDK's
 * content unions are wide and provider-shaped, and we stored exactly what the
 * SDK produced, so re-encoding its full shape here would just chase the SDK's
 * types. The cast back to {@link ModelMessage} is sound for rows this app
 * wrote; gross corruption still fails the envelope and drops the row.
 */
const responseMessagesSchema = z.array(
  z.looseObject({
    role: z.enum(['system', 'user', 'assistant', 'tool']),
    content: z.unknown(),
  }),
)

/**
 * Save one turn (and upsert its conversation row) for `generation`. The
 * turn's position (`seq`) is assigned by Rust inside the insert — never
 * here: this side's view of a conversation can undercount the table (see
 * {@link loadChatMessages} dropping unreadable rows), so a counter derived
 * from it could collide with a row it never saw.
 */
export async function saveChatMessage(input: {
  conversation: ChatConversation
  turn: ChatTurn
  createdMs: number
  generation: number
}): Promise<void> {
  await call(
    'chat_message_save',
    {
      conversation: input.conversation,
      message: {
        id: input.turn.id,
        conversationId: input.conversation.id,
        userText: input.turn.userText,
        // Bytes never enter a row that has them on disk: an attachment with
        // a `path` persists without its in-memory `dataUrl`, which is what
        // keeps restored conversations off the base64 heap.
        attachments: JSON.stringify(
          input.turn.attachments.map(({ dataUrl, ...attachment }) =>
            attachment.path === undefined ? { ...attachment, dataUrl } : attachment,
          ),
        ),
        parts: JSON.stringify(input.turn.parts),
        responseMessages: JSON.stringify(input.turn.responseMessages),
        createdMs: input.createdMs,
      },
      generation: input.generation,
    },
    voidSchema,
  )
}

/** Delete a conversation and its messages (for `generation`). */
export async function deleteChatConversation(id: string, generation: number): Promise<void> {
  await call('chat_conversation_delete', { id, generation }, voidSchema)
}

/** Rename a conversation (for `generation`). */
export async function renameChatConversation(
  id: string,
  title: string,
  generation: number,
): Promise<void> {
  await call('chat_conversation_rename', { id, title, generation }, voidSchema)
}

/** The most recently active conversations, newest first. */
export async function listChatConversations(limit = 50): Promise<ChatConversation[]> {
  return await db
    .selectFrom('chatConversations')
    .select(['id', 'title', 'createdMs', 'updatedMs'])
    .orderBy('updatedMs', 'desc')
    .limit(limit)
    .execute()
}

/**
 * How many of a conversation's most recent turns a restore loads.
 *
 * A restored conversation lives whole in memory: every turn's parts, tool
 * results, model messages, and inlined image attachments, held for as long as
 * the conversation is open. Fifty turns bounds that at a length no real
 * exchange reaches. It costs no context either — what the model sees is
 * already trimmed to its budget by `fitToContextWindow`, from the newest turn
 * backwards — and nothing is lost: the older turns stay in the database,
 * where the conversation is still complete.
 */
export const CHAT_HISTORY_TURN_LIMIT = 50

/**
 * Load a conversation's most recent turns, oldest first. Restored turns are
 * always `done` — a row whose stream never settled (crash mid-turn) comes back
 * with empty `responseMessages`, which `buildHistory` already omits from the
 * model view.
 *
 * `limit` caps how many turns are read (see {@link CHAT_HISTORY_TURN_LIMIT});
 * the rows are taken from the end of the conversation, so what is dropped is
 * always the oldest part of it.
 */
export async function loadChatMessages(
  conversationId: string,
  limit: number = CHAT_HISTORY_TURN_LIMIT,
): Promise<ChatTurn[]> {
  const rows = await db
    .selectFrom('chatMessages')
    .select(['id', 'userText', 'attachments', 'parts', 'responseMessages'])
    .where('conversationId', '=', conversationId)
    // Newest first so the limit keeps the *tail*; reversed below into the
    // reading order every caller expects.
    .orderBy('seq', 'desc')
    .limit(limit)
    .execute()
  return rows.reverse().flatMap((row) => {
    const turn = parseTurn(row)
    if (turn === null) {
      console.error(`dropping unreadable chat message ${row.id} in ${conversationId}`)
      return []
    }
    return [turn]
  })
}

interface StoredMessageRow {
  id: string
  userText: string
  attachments: string
  parts: string
  responseMessages: string
}

function parseTurn(row: StoredMessageRow): ChatTurn | null {
  const attachments = parseJson(row.attachments, attachmentsSchema)
  const parts = parseJson(row.parts, partsSchema)
  const responseMessages = parseJson(row.responseMessages, responseMessagesSchema)
  if (attachments === null || parts === null || responseMessages === null) {
    return null
  }
  return {
    id: row.id,
    userText: row.userText,
    attachments,
    parts,
    // See responseMessagesSchema: envelope-validated, shape owned by the SDK.
    responseMessages: responseMessages as ModelMessage[],
    status: 'done',
  }
}

function parseJson<TOutput>(raw: string, schema: z.ZodType<TOutput>): TOutput | null {
  try {
    const result = schema.safeParse(JSON.parse(raw))
    return result.success ? result.data : null
  } catch {
    return null
  }
}

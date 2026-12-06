import type { LanguageModel, ModelMessage } from 'ai'
import { errorMessage } from '../../errors'
import { languageModel } from '../language-model'
import { loadAiSdk } from '../load-sdk'
import { streamClaudeKoreChat } from '../claude-kore'
import { streamCodexKoreChat } from '../codex-kore'
import { modelContextWindow } from '../provider-catalog'
import { redactSecrets } from '../redact-secrets'
import type { AiProviderConfig } from '../../settings/schema'
import type { CloudGraphContext, CloudSafe } from '../checkers'
import { withMemoryTools, type AgentPromptContext } from '../agent-profiles'
import type { AgentStep, AgentStepOutcome } from './agent-steps'
import { fitToContextWindow } from './context-window'
import { createHostToolRunner } from './host-tools'
import type { ResolvedMcpServer } from '../mcp'
import { MEMORY_TOOL_NAMES } from './memory-tools'
import { chatSystemPrompt } from './system-prompt'
import {
  buildNoteTools,
  noteToolCall,
  noteToolResult,
  type NoteToolCall,
  type NoteToolDeps,
  type NoteToolResult,
  type NoteTools,
} from './tools'

/**
 * The streaming chat engine (Plan 10, read-only first wave): one BYOK call
 * direct from the app to the user's provider, grounded in local notes via the
 * read-only tools. The provider SDK's stream is normalized into a small typed
 * event union so the UI renders text, tool activity, and errors from one
 * shape regardless of provider. Tool payloads stay opaque here — their
 * shapes (and the only code that knows tool names) live in `./tools`.
 */

/**
 * Ceiling on model↔tool round-trips per user turn. The model batches several
 * tool calls into each step, so this is generous headroom for multi-note
 * gathering rather than a tight budget — and the `prepareStep` hook below
 * guarantees the turn still ends with a reply when the ceiling is reached
 * mid-gather (see {@link streamChatTurn}).
 */
export const MAX_STEPS = 12

export interface StreamChatOptions {
  /** The provider entry to call, with `model` set to the model id to use. */
  config: AiProviderConfig
  /** The BYOK API key, or an empty string for no-key compatible endpoints. */
  apiKey: string
  /**
   * Transport for the provider call — the desktop passes its shell fetch
   * (CORS-free, host-allowlisted); tests pass a stub.
   */
  fetchFn: typeof fetch
  /** Full model-facing history including the new user message. */
  messages: ModelMessage[]
  /** Local ISO date for the system prompt (daily-note key space). */
  today: string
  /** Whether note search can use embeddings for meaning-based recall. */
  semanticSearchEnabled: boolean
  /** User-authored instructions appended to Kore's built-in system prompt. */
  customSystemPrompt: string
  /**
   * Graph overview for the system prompt (`loadChatGraphContext`), or
   * `null` to send the prompt without it — required so call sites decide
   * the degraded mode explicitly rather than forgetting the block.
   */
  context: CloudSafe<CloudGraphContext> | null
  /** The active agent's soul + memories for the system prompt. */
  agentContext?: AgentPromptContext | null
  /** The user's "Allow edits" chat setting — gates `set_note_property` and `edit_note`. */
  allowEdits?: boolean | undefined
  /** Effect overrides for the note tools (the desktop's write channel). */
  toolDeps?: NoteToolDeps | undefined
  /** Aborts the provider call mid-stream (the UI's stop button). */
  signal?: AbortSignal
  /** Mid-turn steering — see {@link ChatSteering}. */
  steering?: ChatSteering | undefined
  /**
   * The user's MCP servers for this turn (the Tools toggle or Full Access).
   * Only an engine that can mount them uses them (Claude Code, Codex); the API-key
   * loop has no MCP client.
   */
  mcpServers?: ResolvedMcpServer[] | undefined
  /**
   * Also load the user's own MCP setup from the CLI's config (servers and
   * connectors set up outside Kore). Only for a turn that may use MCP at all
   * and whose vault opted in (`ownMcpVaults`).
   */
  ownMcp?: boolean | undefined
}

/**
 * Mid-turn steering: once the turn is live, `onSteerReady` receives the
 * function that delivers one more user message into it. For the BYOK engine
 * that means cutting the in-flight generation at the SDK's safe point (the
 * completed steps stay paired, the interrupted step keeps its partial
 * text), appending the message as a user turn, and continuing on the
 * combined history — one turn, one transcript, nothing lost. The promise
 * resolves once the turn has taken the message and rejects when the turn
 * ends without doing so (already settled, stopped, or failed first);
 * callers then queue the message instead.
 */
export interface ChatSteering {
  onSteerReady: (steer: (text: string) => Promise<void>) => void
}

/** One normalized event in a chat turn's stream. */
export type ChatStreamEvent =
  | { type: 'text-delta'; text: string }
  /** The model's readable reasoning summary grew (an empty text opens the block). */
  | { type: 'reasoning-delta'; text: string }
  /** The model stopped thinking and moved on to acting or answering. */
  | { type: 'reasoning-end'; durationMs: number }
  | { type: 'tool-call'; call: NoteToolCall }
  | { type: 'tool-result'; result: NoteToolResult }
  | { type: 'tool-error'; toolCallId: string; message: string }
  /** A CLI engine started a tool call inside its own loop. */
  | { type: 'agent-step'; step: AgentStep }
  /** That tool call settled. */
  | { type: 'agent-step-end'; id: string; outcome: AgentStepOutcome }
  /** A user message steered into the turn, at the point the reply split around it. */
  | { type: 'steer'; text: string }
  | { type: 'error'; message: string; messages: ModelMessage[] }
  | { type: 'aborted'; messages: ModelMessage[] }
  | { type: 'complete'; messages: ModelMessage[] }

/**
 * Run one chat turn against the user's configured provider, yielding
 * normalized {@link ChatStreamEvent}s. The history is first fitted to the
 * model's context budget ({@link fitToContextWindow}) — a long conversation
 * trims its oldest turns here rather than erroring at the provider. See
 * {@link streamChatTurn} for the stream's contract; a provider that fails to
 * load ends the stream with an `error` event like any other failure.
 */
export async function* streamChat(options: StreamChatOptions): AsyncGenerator<ChatStreamEvent> {
  const messages = fitToContextWindow(options.messages, {
    contextWindow: modelContextWindow(options.config.provider, options.config.model),
    systemPrompt: chatSystemPrompt({
      today: options.today,
      context: options.context,
      semanticSearchEnabled: options.semanticSearchEnabled,
      customSystemPrompt: options.customSystemPrompt,
      agentContext: turnAgentContext(options.agentContext, options.toolDeps),
      allowEdits: options.allowEdits,
    }),
  })
  const turn: ChatTurnOptions = {
    messages,
    today: options.today,
    semanticSearchEnabled: options.semanticSearchEnabled,
    customSystemPrompt: options.customSystemPrompt,
    context: options.context,
    agentContext: options.agentContext ?? null,
    allowEdits: options.allowEdits,
    toolDeps: options.toolDeps,
    signal: options.signal,
    steering: options.steering,
    smoothText: true,
  }
  if (options.config.provider === 'claude-cli' || options.config.provider === 'codex-cli') {
    // A subscription CLI runs the loop on the user's own account; the
    // tools, prompt and proposal cards are this engine's own (see
    // `../claude-kore`, `../codex-kore`).
    const setup = chatTurnSetup(turn)
    const run =
      options.config.provider === 'claude-cli' ? streamClaudeKoreChat : streamCodexKoreChat
    yield* run({
      model: options.config.model,
      instructions: setup.instructions,
      messages,
      tools: await createHostToolRunner(setup.tools, setup.activeTools),
      mcpServers: options.mcpServers ?? [],
      ownMcp: options.ownMcp === true,
      signal: options.signal,
      steering: options.steering,
    })
    return
  }
  let model: LanguageModel
  try {
    model = await languageModel(options.config, options.apiKey, options.fetchFn)
  } catch (cause) {
    yield {
      type: 'error',
      message: redactSecrets(errorMessage(cause), [options.apiKey]),
      messages: [],
    }
    return
  }
  // The exact key is known only here; the transcript scrubs key-shaped
  // tokens for every engine, this also catches a key with no known prefix.
  for await (const event of streamChatTurn(model, turn)) {
    yield event.type === 'error' || event.type === 'tool-error'
      ? { ...event, message: redactSecrets(event.message, [options.apiKey]) }
      : event
  }
}

/** {@link streamChatTurn}'s options: {@link StreamChatOptions} minus provider wiring. */
export interface ChatTurnOptions {
  /** Full model-facing history including the new user message. */
  messages: ModelMessage[]
  /** Local ISO date for the system prompt (daily-note key space). */
  today: string
  /** Whether note search can use embeddings for meaning-based recall. */
  semanticSearchEnabled: boolean
  /** User-authored instructions appended to Kore's built-in system prompt. */
  customSystemPrompt: string
  /** Graph overview for the system prompt, or `null` to omit the block. */
  context: CloudSafe<CloudGraphContext> | null
  /** The active agent's soul + memories for the system prompt. */
  agentContext?: AgentPromptContext | null
  /** The user's "Allow edits" chat setting — gates `set_note_property` and `edit_note`. */
  allowEdits?: boolean | undefined
  /** Aborts the provider call mid-stream (the UI's stop button). */
  signal?: AbortSignal | undefined
  /** Effect overrides for the note tools (desktop write channel, tests). */
  toolDeps?: NoteToolDeps | undefined
  /** Mid-turn steering — see {@link ChatSteering}. */
  steering?: ChatSteering | undefined
  /**
   * Release reply text word by word instead of in the provider's network
   * bursts, so it reads as written rather than pasted. The app's turns set
   * it; the engine's own tests keep the provider's exact chunks.
   */
  smoothText?: boolean | undefined
}

/** Why a steer's promise rejects when the turn ended before taking it. */
const STEER_TOO_LATE = 'The reply ended before the message could be steered in.'

interface PendingSteer {
  text: string
  resolve: () => void
  reject: (cause: Error) => void
}

/**
 * The engine under {@link streamChat}, taking a concrete model — the seam
 * tests drive with a mock model instead of a provider. The stream terminates
 * with exactly one of `complete`, `aborted`, or `error` — each carrying the
 * assistant/tool messages to append to the model history. For a cut-short
 * turn those are the completed steps' messages (kept properly paired — a
 * dangling tool call without its result would be rejected by providers on
 * the next turn) plus the interrupted step's partial text, so the history
 * the next turn resends matches what stayed on screen.
 *
 * A turn runs as one or more *legs*: a steer ({@link ChatSteering}) aborts
 * the leg in flight, keeps what it produced, appends the steer as a user
 * message, yields a `steer` event where the reply split, and starts the
 * next leg on the combined history. The terminal event carries every leg's
 * messages in order, steers included — so the persisted turn and the
 * history the next turn resends read exactly as the transcript does.
 */
export async function* streamChatTurn(
  model: LanguageModel,
  options: ChatTurnOptions,
): AsyncGenerator<ChatStreamEvent> {
  const leg = chatTurnSetup(options)

  // What finished legs contributed, each followed by the steer that ended it.
  let settled: ModelMessage[] = []
  // Steers received since the leg in flight started; they end that leg. Each
  // settles its caller's promise only once it is decided: resolved when the
  // next leg takes it, rejected when the turn ends first (Stop, an error, a
  // consumer that stopped listening) — the caller then queues it instead,
  // so a message the user already sent is never silently dropped.
  const pendingSteers: PendingSteer[] = []
  const rejectPending = (message: string) => {
    for (const steer of pendingSteers.splice(0)) {
      steer.reject(new Error(message))
    }
  }
  let inFlight: AbortController | null = null
  let done = false
  options.steering?.onSteerReady(
    (text: string): Promise<void> =>
      new Promise<void>((resolve, reject) => {
        if (done) {
          reject(new Error(STEER_TOO_LATE))
          return
        }
        pendingSteers.push({ text, resolve, reject })
        inFlight?.abort()
      }),
  )

  try {
    for (;;) {
      const controller = new AbortController()
      inFlight = controller
      const outer = options.signal
      const forwardAbort = () => controller.abort()
      // A steer received while the previous leg wound down (the `steer`
      // yield is a suspension point) ends this leg before it starts.
      if (outer?.aborted === true || pendingSteers.length > 0) {
        controller.abort()
      }
      outer?.addEventListener('abort', forwardAbort)
      // streamLeg never throws — every failure comes back as its result.
      const result = yield* streamLeg(
        model,
        leg,
        [...options.messages, ...settled],
        controller.signal,
        options.smoothText === true,
      )
      outer?.removeEventListener('abort', forwardAbort)
      // A steer only redirects a leg the user did not stop and that did not
      // fail — a stopped turn stays stopped; an error is reported as such.
      if (pendingSteers.length > 0 && outer?.aborted !== true && result.kind !== 'error') {
        const steers = pendingSteers.splice(0)
        settled = [
          ...settled,
          ...result.messages,
          ...steers.map((steer): ModelMessage => ({ role: 'user', content: steer.text })),
        ]
        for (const steer of steers) {
          steer.resolve()
          yield { type: 'steer', text: steer.text }
        }
        continue
      }
      done = true
      rejectPending(STEER_TOO_LATE)
      const messages = [...settled, ...result.messages]
      switch (result.kind) {
        case 'complete':
          yield { type: 'complete', messages }
          return
        case 'aborted':
          yield { type: 'aborted', messages }
          return
        case 'error':
          yield { type: 'error', message: result.message, messages }
          return
      }
    }
  } finally {
    done = true
    rejectPending(STEER_TOO_LATE)
    // A consumer that stops iterating mid-leg takes the provider call down
    // with it.
    inFlight?.abort()
    inFlight = null
  }
}

/** What one turn gives its model, whichever loop runs it. */
export interface ChatTurnSetup {
  tools: NoteTools
  /** The tools the model sees: the memory tools only in a kit vault. */
  activeTools: (keyof NoteTools)[]
  /** The chat system prompt. */
  instructions: string
}

/** Build the turn's tool set and system prompt from its options. */
export function chatTurnSetup(options: ChatTurnOptions): ChatTurnSetup {
  const tools = buildNoteTools({
    ...options.toolDeps,
    semanticSearchEnabled: options.semanticSearchEnabled,
    allowEdits: options.allowEdits,
  })
  return {
    tools,
    activeTools: activeToolNames(tools, options.toolDeps),
    instructions: chatSystemPrompt({
      today: options.today,
      context: options.context,
      semanticSearchEnabled: options.semanticSearchEnabled,
      customSystemPrompt: options.customSystemPrompt,
      agentContext: turnAgentContext(options.agentContext, options.toolDeps),
      allowEdits: options.allowEdits,
    }),
  }
}

/** Whether this turn can write the vault's cyber-brain memory. */
function hasMemoryKit(toolDeps: NoteToolDeps | undefined): boolean {
  return toolDeps?.memoryWriteFn != null
}

/** Every tool, minus the memory tools outside a kit vault. */
function activeToolNames(
  tools: NoteTools,
  toolDeps: NoteToolDeps | undefined,
): (keyof NoteTools)[] {
  const names = Object.keys(tools) as (keyof NoteTools)[]
  if (hasMemoryKit(toolDeps)) return names
  const memory = new Set<string>(MEMORY_TOOL_NAMES)
  return names.filter((name) => !memory.has(name))
}

/** The prompt context, told the memory tools exist when they do. */
function turnAgentContext(
  context: AgentPromptContext | null | undefined,
  toolDeps: NoteToolDeps | undefined,
): AgentPromptContext | null {
  if (context == null) return null
  return hasMemoryKit(toolDeps) ? withMemoryTools(context) : context
}

type LegResult =
  | { kind: 'complete'; messages: ModelMessage[] }
  | { kind: 'aborted'; messages: ModelMessage[] }
  | { kind: 'error'; message: string; messages: ModelMessage[] }

/**
 * One provider call with its tool loop. Returns how it ended and the
 * messages it contributed: the full response for a completed leg; for a
 * cut-short one, the completed steps' messages (properly paired) plus the
 * interrupted step's partial text.
 */
async function* streamLeg(
  model: LanguageModel,
  leg: ChatTurnSetup,
  messages: ModelMessage[],
  signal: AbortSignal,
  smoothText: boolean,
): AsyncGenerator<ChatStreamEvent, LegResult> {
  // Messages for all *completed* steps (cumulative, assistant/tool pairs)…
  let stepMessages: ModelMessage[] = []
  // …and the text streamed so far in the step still in flight.
  let pendingText = ''
  const partialMessages = (): ModelMessage[] =>
    pendingText === ''
      ? stepMessages
      : [...stepMessages, { role: 'assistant', content: pendingText }]

  // When the reasoning block in flight started; null while the model is not
  // thinking. Summary parts arrive as several start/end pairs, so the block
  // closes only once the model does something else.
  let thinkingSince: number | null = null
  const endThinking = (): ChatStreamEvent | null => {
    if (thinkingSince === null) {
      return null
    }
    const durationMs = Date.now() - thinkingSince
    thinkingSince = null
    return { type: 'reasoning-end', durationMs }
  }

  try {
    const { isStepCount, smoothStream, streamText } = await loadAiSdk()
    const result = streamText({
      model,
      instructions: leg.instructions,
      messages,
      tools: leg.tools,
      activeTools: leg.activeTools,
      stopWhen: isStepCount(MAX_STEPS),
      // On the final permitted step, disable tools so the model must answer
      // from what it has already gathered. Without this a turn still calling
      // tools when the ceiling fires ends on a tool result with no reply — the
      // user sees tool activity, then silence. `stepNumber` counts completed
      // steps, so the last step that runs is `MAX_STEPS - 1`.
      prepareStep: ({ stepNumber }) => (stepNumber >= MAX_STEPS - 1 ? { toolChoice: 'none' } : {}),
      abortSignal: signal,
      // Providers deliver text in network-sized bursts; release it word by
      // word so the reply reads as written, not pasted.
      experimental_transform: smoothText ? [smoothStream<NoteTools>({ chunking: 'word' })] : [],
      // `step.response.messages` holds only the messages that step created,
      // so the running history is accumulated here rather than assigned.
      onStepEnd: (step) => {
        stepMessages = [...stepMessages, ...step.response.messages]
      },
    })

    for await (const part of result.stream) {
      if (
        thinkingSince !== null &&
        part.type !== 'reasoning-start' &&
        part.type !== 'reasoning-delta' &&
        part.type !== 'reasoning-end'
      ) {
        const ended = endThinking()
        if (ended !== null) {
          yield ended
        }
      }
      switch (part.type) {
        case 'reasoning-start':
          if (thinkingSince === null) {
            thinkingSince = Date.now()
            yield { type: 'reasoning-delta', text: '' }
          }
          break
        case 'reasoning-delta':
          if (part.text !== '') {
            yield { type: 'reasoning-delta', text: part.text }
          }
          break
        case 'text-delta':
          pendingText += part.text
          yield { type: 'text-delta', text: part.text }
          break
        case 'finish-step':
          // onStepEnd has already folded this step's text into
          // stepMessages; only unfinished-step text may count as partial.
          pendingText = ''
          break
        case 'tool-call': {
          const call = noteToolCall(part)
          if (call) {
            yield { type: 'tool-call', call }
          }
          break
        }
        case 'tool-result': {
          const toolResult = noteToolResult(part)
          if (toolResult) {
            yield { type: 'tool-result', result: toolResult }
          }
          break
        }
        case 'tool-error':
          yield {
            type: 'tool-error',
            toolCallId: part.toolCallId,
            message: errorMessage(part.error),
          }
          break
        case 'abort':
          return { kind: 'aborted', messages: partialMessages() }
        case 'error':
          return { kind: 'error', message: errorMessage(part.error), messages: partialMessages() }
        default:
          break
      }
    }

    const ended = endThinking()
    if (ended !== null) {
      yield ended
    }
    return { kind: 'complete', messages: await result.responseMessages }
  } catch (cause) {
    // Belt and braces: most failures surface as `error` parts above, but a
    // synchronous throw (bad config, aborted before first byte) lands here.
    if (signal.aborted) {
      return { kind: 'aborted', messages: partialMessages() }
    }
    return { kind: 'error', message: errorMessage(cause), messages: partialMessages() }
  }
}

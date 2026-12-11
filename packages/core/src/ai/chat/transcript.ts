import type { FilePart, ModelMessage, TextPart } from 'ai'
import { attachedFileBlock, decodeDataUrlText, isTextMediaType } from './attachment-types'
import type { AgentStep, AgentStepOutcome } from './agent-steps'
import { redactSecrets } from '../redact-secrets'
import type { ChatStreamEvent } from './stream-chat'
import type { NoteEditDecision, NoteToolCall, NoteToolResult } from './tools'

/**
 * The chat conversation model (Plan 10). A {@link ChatTurn} is the single
 * source of truth for one exchange: the user's text and image attachments,
 * the assistant's renderable parts, and the model-facing messages the turn
 * contributed. Hosts store only turns — the history a new turn resends is
 * *derived* via {@link buildHistory}, so the transcript and the model's view
 * can never drift apart. The same record is what the store persists
 * (`./store`), so a restored conversation renders and resends identically.
 *
 * Parts are built by folding the engine's {@link ChatStreamEvent}s with
 * {@link appendEvent} (pure, so the fold is unit-testable without
 * streaming). Tool parts are generic — only the chip that renders them
 * switches on which tool it was.
 */

/** One file the user attached to a chat turn (an image, PDF, or text file — see `./attachment-types`). */
export interface ChatAttachment {
  id: string
  /** Original filename — the preview's alt text and accessible labels. */
  name: string
  /** IANA media type, e.g. `image/png`. */
  mediaType: string
  /**
   * The file bytes as a `data:` URL. Present on a freshly attached file
   * (the composer preview and the provider payload) and hydrated back from
   * disk at send time for restored turns; absent on a persisted row whose
   * bytes live at {@link ChatAttachment.path}, so a restored conversation
   * no longer carries base64 on the heap.
   */
  dataUrl?: string | undefined
  /**
   * Graph-relative file the bytes were persisted to
   * (`.kore/chat-attachments/<conversation>/<attachment>.<ext>`), set
   * once the send path lands them on disk. Legacy rows carry only
   * {@link ChatAttachment.dataUrl}.
   */
  path?: string | undefined
}

/** One renderable slice of an assistant message. */
export type AssistantPart =
  | { kind: 'text'; text: string }
  | { kind: 'tool'; call: NoteToolCall; result: NoteToolResult | null; error: string | null }
  | { kind: 'notice'; tone: 'error' | 'info'; text: string }
  /** Notes an edit-mode agent run touched (vs its pre-run snapshot). */
  | { kind: 'changes'; paths: string[] }
  /** The `[[mentioned]]` notes whose content rode along with this turn. */
  | { kind: 'context'; notes: { path: string; title: string; excerpt: string }[] }
  /** A user message steered into the live turn mid-run. */
  | { kind: 'steer'; text: string }
  /**
   * The model reasoning before it acts: the provider's readable summary of
   * its thinking (possibly empty — some providers think without one).
   * `durationMs` is null while the model is still thinking.
   */
  | { kind: 'thinking'; text: string; durationMs: number | null }
  /** A tool call a CLI engine ran in its own loop; `outcome` null while running. */
  | { kind: 'step'; step: AgentStep; outcome: AgentStepOutcome | null }

/** One user message and everything the assistant did in response. */
export interface ChatTurn {
  id: string
  userText: string
  /** Files attached to the user message (possibly its whole content). */
  attachments: ChatAttachment[]
  parts: AssistantPart[]
  /** The model-facing messages this turn contributed once it settled. */
  responseMessages: ModelMessage[]
  status: 'streaming' | 'done'
}

/** One note a turn carried as context (a `[[mention]]` or automatic recall). */
export type ContextNote = Extract<AssistantPart, { kind: 'context' }>['notes'][number]

/**
 * Every note a conversation carried as context, once each, in first-use
 * order. A note the user mentioned in any turn counts as mentioned: an
 * explicit reference outranks the recall that may have surfaced it too.
 */
export function conversationContextNotes(turns: readonly ChatTurn[]): ContextNote[] {
  const byPath = new Map<string, ContextNote>()
  for (const turn of turns) {
    for (const part of turn.parts) {
      if (part.kind !== 'context') {
        continue
      }
      for (const note of part.notes) {
        if (!byPath.has(note.path)) {
          byPath.set(note.path, note)
        }
      }
    }
  }
  return [...byPath.values()]
}

/** Whether a tool part is still awaiting its outcome. */
export function isToolPending(part: Extract<AssistantPart, { kind: 'tool' }>): boolean {
  return part.result === null && part.error === null
}

/**
 * Shown when a turn settles with no reply for the user — neither answer text
 * nor a notice of its own. The usual cause is the model spending its whole
 * step budget on tool calls without ever synthesizing (the engine's
 * `prepareStep` guards against this, so this is a backstop), but an empty
 * provider response lands here too.
 */
export const NO_REPLY_NOTICE =
  'I couldn’t finish answering — try narrowing your question or asking again.'

/** How a tool call cut short by a steer settles in its chip. */
export const STEER_INTERRUPTED = 'Interrupted — steered.'

/** Whether the parts already carry something the user can read as a reply. */
function hasRenderableReply(parts: AssistantPart[]): boolean {
  return parts.some(
    (part) => (part.kind === 'text' && part.text.trim() !== '') || part.kind === 'notice',
  )
}

/** Fold one stream event into an assistant message's parts (immutable). */
export function appendEvent(parts: AssistantPart[], event: ChatStreamEvent): AssistantPart[] {
  switch (event.type) {
    case 'text-delta': {
      const last = parts.at(-1)
      if (last?.kind === 'text') {
        return [...parts.slice(0, -1), { kind: 'text', text: last.text + event.text }]
      }
      return [...parts, { kind: 'text', text: event.text }]
    }
    case 'reasoning-delta': {
      const last = parts.at(-1)
      if (last?.kind === 'thinking' && last.durationMs === null) {
        return [...parts.slice(0, -1), { ...last, text: last.text + event.text }]
      }
      return [...parts, { kind: 'thinking', text: event.text, durationMs: null }]
    }
    case 'reasoning-end':
      return settleThinking(parts, event.durationMs)
    case 'tool-call':
      return [...parts, { kind: 'tool', call: event.call, result: null, error: null }]
    case 'tool-result':
      return parts.map((part) =>
        part.kind === 'tool' && part.call.toolCallId === event.result.toolCallId
          ? { ...part, result: event.result }
          : part,
      )
    case 'agent-step':
      // A repeated snapshot of the same call must not add a second row.
      return parts.some((part) => part.kind === 'step' && part.step.id === event.step.id)
        ? parts
        : [...parts, { kind: 'step', step: event.step, outcome: null }]
    case 'agent-step-end':
      return parts.map((part) =>
        part.kind === 'step' && part.step.id === event.id
          ? { ...part, outcome: event.outcome }
          : part,
      )
    case 'tool-error': {
      // Error text is persisted with the turn: never let a key echoed back
      // by a provider land in chat history.
      const message = redactSecrets(event.message)
      // A failed call is one quiet chip, never a red notice: the agent
      // usually fixes the call and goes on, and the error itself waits
      // behind the chip for whoever wants it.
      const known = parts.some(
        (part) => part.kind === 'tool' && part.call.toolCallId === event.toolCallId,
      )
      if (known) {
        return settleTools(parts, message, event.toolCallId)
      }
      return [
        ...parts,
        {
          kind: 'tool',
          call: { tool: 'failed', toolCallId: event.toolCallId, name: event.toolName ?? 'tool' },
          result: null,
          error: message,
        },
      ]
    }
    case 'error': {
      const message = redactSecrets(event.message)
      // A terminal event settles every still-pending tool call — a chip must
      // never keep spinning after its turn is over.
      return [
        ...settleSteps(settleTools(settleThinking(parts, null), message), message),
        { kind: 'notice', tone: 'error', text: message },
      ]
    }
    case 'steer':
      // The steer cut the leg in flight: a tool call still pending there
      // was dropped from the history (never paired with a result), so its
      // chip settles rather than spinning on into the next leg.
      return [...settleTools(parts, STEER_INTERRUPTED), { kind: 'steer', text: event.text }]
    case 'aborted':
      return [
        ...settleSteps(settleTools(settleThinking(parts, null), 'Stopped.'), 'Stopped.'),
        { kind: 'notice', tone: 'info', text: 'Stopped.' },
      ]
    case 'complete':
      // A turn can settle with no reply — e.g. the model spent its whole step
      // budget on tool calls and never synthesized. Rather than leave the user
      // with tool chips and silence, surface a notice.
      // A step whose result line never came (the CLI's own bookkeeping)
      // stops spinning: the run finished cleanly around it.
      return hasRenderableReply(parts)
        ? settleSteps(settleThinking(parts, null), null)
        : [
            ...settleSteps(settleThinking(parts, null), null),
            { kind: 'notice', tone: 'info', text: NO_REPLY_NOTICE },
          ]
  }
}

/** The tools whose result is a proposal the user decides on (accept, undo). */
const PROPOSAL_TOOLS: ReadonlySet<NoteToolCall['tool']> = new Set([
  'setProperty',
  'editNote',
  'setTagIcon',
  'setTagSchema',
  'setNoteType',
])

/** Whether a settled tool result is one of the proposals the user decides on. */
function isProposal(
  result: NoteToolResult,
): result is Extract<NoteToolResult, { decision: NoteEditDecision }> {
  return PROPOSAL_TOOLS.has(result.tool)
}

/**
 * Whether a tool part is plain activity (a read, a listing, a failed call)
 * that can fold away once the turn settles. A proposal stays in view: the
 * user still has to accept it or may want to undo it.
 */
export function isFoldableToolPart(part: Extract<AssistantPart, { kind: 'tool' }>): boolean {
  return !PROPOSAL_TOOLS.has(part.call.tool)
}

/**
 * Record the user's decision on the proposal `toolCallId` — a note edit, a
 * tag-icon or tag-schema change, a note's type: the tool results that carry a
 * `decision` (immutable). Parts that are not that proposal, or whose proposal was
 * refused, pass through untouched — a refusal has nothing to accept.
 */
export function settleNoteEdit(
  parts: AssistantPart[],
  toolCallId: string,
  decision: Exclude<NoteEditDecision, 'pending'>,
): AssistantPart[] {
  return parts.map((part): AssistantPart => {
    if (
      part.kind !== 'tool' ||
      part.result === null ||
      !isProposal(part.result) ||
      part.result.toolCallId !== toolCallId ||
      part.result.error !== null
    ) {
      return part
    }
    return { ...part, result: { ...part.result, decision } }
  })
}

/**
 * Close the thinking block still open: with how long it ran, or — when the
 * turn ended under it — with no duration (0, so it reads as settled).
 */
function settleThinking(parts: AssistantPart[], durationMs: number | null): AssistantPart[] {
  return parts.map(
    (part): AssistantPart =>
      part.kind === 'thinking' && part.durationMs === null
        ? { ...part, durationMs: durationMs ?? 0 }
        : part,
  )
}

/**
 * Settle every still-running step when the turn ends: as failed with
 * `message`, or (null) as finished without a summary.
 */
function settleSteps(parts: AssistantPart[], message: string | null): AssistantPart[] {
  return parts.map(
    (part): AssistantPart =>
      part.kind === 'step' && part.outcome === null
        ? { ...part, outcome: { error: message, summary: null } }
        : part,
  )
}

/**
 * Mark pending tool parts as failed with `message` — one call when a tool
 * errors (scoped by `toolCallId`), every still-pending call when the turn
 * itself ends in abort or error.
 */
function settleTools(
  parts: AssistantPart[],
  message: string,
  toolCallId?: string,
): AssistantPart[] {
  return parts.map(
    (part): AssistantPart =>
      part.kind === 'tool' &&
      isToolPending(part) &&
      (toolCallId === undefined || part.call.toolCallId === toolCallId)
        ? { ...part, error: message }
        : part,
  )
}

/**
 * The model-facing user message for one turn: plain text when nothing is
 * attached, otherwise the attachments followed by the typed text — which may
 * be absent entirely for an attachment-only message. Images and PDFs ride as
 * file parts (the data URL is the payload, the name rides as `filename`);
 * text files are decoded into `<attached-file>` text blocks, which every
 * engine reads, file channel or not.
 */
export function userMessage(text: string, attachments: readonly ChatAttachment[]): ModelMessage {
  // Only hydrated attachments ride: a path-only attachment (restored from
  // disk, hydration failed or skipped) degrades to the text alone rather
  // than sending an empty payload the provider would reject.
  const withBytes = attachments.filter(
    (attachment): attachment is ChatAttachment & { dataUrl: string } =>
      attachment.dataUrl !== undefined,
  )
  if (withBytes.length === 0) {
    return { role: 'user', content: text }
  }
  const parts = withBytes.map((attachment): FilePart | TextPart => {
    const decoded = isTextMediaType(attachment.mediaType)
      ? decodeDataUrlText(attachment.dataUrl)
      : null
    if (decoded !== null) {
      return { type: 'text', text: attachedFileBlock(attachment.name, decoded) }
    }
    return {
      type: 'file',
      data: attachment.dataUrl,
      mediaType: attachment.mediaType,
      filename: attachment.name,
    }
  })
  return {
    role: 'user',
    content: [...parts, ...(text === '' ? [] : [{ type: 'text' as const, text }])],
  }
}

/**
 * The model-facing history a new turn resends: every user message followed
 * by the messages its turn contributed (tool calls and results included —
 * settled turns carry them even when stopped or failed part-way).
 *
 * A turn that produced **nothing** — failed before the provider replied, or
 * stopped before any output — is omitted user message and all: resending an
 * unanswered question would break the role alternation some providers
 * enforce, and invite the model to answer a question the transcript shows
 * as failed.
 */
export function buildHistory(turns: readonly ChatTurn[]): ModelMessage[] {
  return turns
    .filter((turn) => turn.responseMessages.length > 0)
    .flatMap((turn): ModelMessage[] => [
      userMessage(turn.userText, turn.attachments),
      ...turn.responseMessages,
    ])
}

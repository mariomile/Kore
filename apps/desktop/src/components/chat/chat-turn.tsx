import type { ReactElement } from 'react'
import {
  isFoldableToolPart,
  isToolPending,
  type AssistantPart,
  type ChatTurn as ChatTurnModel,
} from '@kore/core'
import { Bubble, BubbleContent } from '@/components/ui/bubble'
import { Message, MessageContent, MessageFooter, MessageGroup } from '@/components/ui/message'
import { useAnswerLinkNavigation } from '@/editor/use-answer-link-navigation'
import { useWikiLinkNavigation } from '@/editor/use-wiki-link-navigation'
import { assistantReplyMarkdown } from '@/lib/chat-copy'
import { ChatActivityFold } from './chat-activity-fold'
import { ChatAgentSteps } from './chat-agent-steps'
import { ChatAssistantPart } from './chat-assistant-part'
import { ChatCopyButton } from './chat-copy-button'
import { ChatSaveNoteButton } from './chat-save-note-button'
import { ChatToolChip } from './chat-tool-chip'
import { ChatWorkingIndicator } from './chat-thinking'
import { ChatUserAttachments } from './chat-user-attachments'

type StepPart = Extract<AssistantPart, { kind: 'step' }>
type ToolPart = Extract<AssistantPart, { kind: 'tool' }>

type RenderBlock =
  | { kind: 'part'; part: Exclude<AssistantPart, StepPart>; index: number }
  | { kind: 'steps'; steps: StepPart[]; index: number }
  | { kind: 'tools'; tools: ToolPart[]; index: number }

/**
 * Parts in render order, with each run of consecutive agent steps, and each
 * run of read-only tool chips, as one foldable block.
 */
function renderBlocks(parts: readonly AssistantPart[]): RenderBlock[] {
  const blocks: RenderBlock[] = []
  for (const [index, part] of parts.entries()) {
    const last = blocks.at(-1)
    if (part.kind === 'step') {
      if (last?.kind === 'steps') {
        last.steps.push(part)
      } else {
        blocks.push({ kind: 'steps', steps: [part], index })
      }
    } else if (part.kind === 'tool' && isFoldableToolPart(part)) {
      if (last?.kind === 'tools') {
        last.tools.push(part)
      } else {
        blocks.push({ kind: 'tools', tools: [part], index })
      }
    } else {
      blocks.push({ kind: 'part', part, index })
    }
  }
  return blocks
}

/**
 * Whether a streaming turn already shows motion of its own: reply text
 * arriving, a live thinking line, or a tool still running with its
 * spinner. Otherwise the turn adds a live "Thinking" line at its foot.
 */
function visiblyMoving(parts: readonly AssistantPart[]): boolean {
  const last = parts.at(-1)
  if (last?.kind === 'text' || (last?.kind === 'thinking' && last.durationMs === null)) {
    return true
  }
  return parts.some(
    (part) =>
      (part.kind === 'tool' && isToolPending(part)) ||
      (part.kind === 'step' && part.outcome === null),
  )
}

interface ChatTurnProps {
  turn: ChatTurnModel
}

/**
 * One conversation turn: the user's message and images render through
 * shadcn chat primitives, followed by assistant text, tool markers, and
 * notices in the order the engine produced them.
 *
 * Streaming and settled replies share the read-only markdown preview, so
 * formatting and clickable `[[citations]]` appear before the turn finishes.
 *
 * Wiki navigation passes a null generation deliberately: a clicked citation
 * that doesn't resolve must never *create* a note the model hallucinated.
 *
 * A settled turn that produced answer text gets a copy button revealed by
 * hovering the response content or focusing the action; a turn that only ran
 * tools or errored has nothing to copy, so it gets none.
 */
export function ChatTurn({ turn }: ChatTurnProps): ReactElement {
  const navigateWikiLink = useWikiLinkNavigation(null)
  const navigateAnswerLink = useAnswerLinkNavigation(navigateWikiLink)
  const replyMarkdown = turn.status === 'done' ? assistantReplyMarkdown(turn) : null

  return (
    <MessageGroup className="gap-6">
      <Message align="end">
        <MessageContent className="items-end gap-2">
          <ChatUserAttachments attachments={turn.attachments} />
          {turn.userText !== '' ? (
            <Bubble align="end" variant="muted" className="max-w-[85%]">
              <BubbleContent className="kore-chat-message !bg-surface-hover px-4 py-2 leading-normal whitespace-pre-wrap !text-text">
                {turn.userText}
              </BubbleContent>
            </Bubble>
          ) : null}
        </MessageContent>
      </Message>

      <Message align="start">
        <MessageContent className="group/assistant-response w-fit max-w-full gap-2">
          {renderBlocks(turn.parts).map((block) =>
            block.kind === 'steps' ? (
              <ChatAgentSteps key={block.index} steps={block.steps} turnStatus={turn.status} />
            ) : block.kind === 'tools' ? (
              <ChatActivityFold
                key={block.index}
                count={block.tools.length}
                failed={block.tools.filter((part) => part.error !== null).length}
                working={block.tools.some(isToolPending)}
                liveLabel={null}
                turnStatus={turn.status}
                label="Tool activity"
              >
                {block.tools.map((part) => (
                  <li key={part.call.toolCallId} className="min-w-0">
                    <ChatToolChip part={part} turnStatus={turn.status} />
                  </li>
                ))}
              </ChatActivityFold>
            ) : (
              <ChatAssistantPart
                key={block.index}
                part={block.part}
                status={turn.status}
                onWikiLinkClick={navigateWikiLink}
                onNoteLinkClick={navigateAnswerLink}
              />
            ),
          )}
          {turn.status === 'streaming' && !visiblyMoving(turn.parts) ? (
            <ChatWorkingIndicator />
          ) : null}
          {replyMarkdown !== null ? (
            /* Hover-revealed on fine pointers; a touch screen has no hover,
               so coarse pointers get the actions always visible. */
            <MessageFooter className="pointer-events-none -mt-1 opacity-0 transition-opacity duration-100 group-hover/assistant-response:pointer-events-auto group-hover/assistant-response:opacity-100 group-focus-within/assistant-response:pointer-events-auto group-focus-within/assistant-response:opacity-100 pointer-coarse:pointer-events-auto pointer-coarse:opacity-100">
              <ChatCopyButton text={replyMarkdown} />
              <ChatSaveNoteButton userText={turn.userText} text={replyMarkdown} />
            </MessageFooter>
          ) : null}
        </MessageContent>
      </Message>
    </MessageGroup>
  )
}

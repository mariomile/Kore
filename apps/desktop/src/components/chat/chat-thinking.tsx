import { useState, type ReactElement } from 'react'
import type { AssistantPart } from '@kore/core'
import { ChevronDown, ChevronRight } from '@/components/icons'
import { MarkdownPreview } from '@/editor/markdown-preview'

type ThinkingPart = Extract<AssistantPart, { kind: 'thinking' }>

/**
 * The newest `**Heading**` of a reasoning summary — what the model is
 * working on right now, the way the summaries title each thought.
 */
export function thinkingHeadline(text: string): string | null {
  let headline: string | null = null
  for (const match of text.matchAll(/\*\*([^*\n]+)\*\*/g)) {
    headline = match[1]?.trim() || headline
  }
  return headline
}

/** `Thought for 12s` — seconds under a minute, then minutes. */
export function thoughtForLabel(durationMs: number): string {
  const seconds = Math.round(durationMs / 1000)
  if (seconds < 1) {
    return 'Thought'
  }
  if (seconds < 60) {
    return `Thought for ${seconds}s`
  }
  return `Thought for ${Math.round(seconds / 60)}m`
}

/**
 * A live status line: the label sweeps with a soft highlight, the way a
 * reply that is still being worked on reads in every chat app. Static under
 * reduced motion.
 */
export function ChatLiveLabel({ children }: { children: string }): ReactElement {
  return (
    <span className="kore-chat-shimmer min-w-0 truncate" aria-live="polite">
      {children}
    </span>
  )
}

/**
 * Shown at the foot of a streaming turn whenever nothing else is visibly
 * moving — before the first token, and between a tool's result and the
 * reply — so the wait never reads as a frozen screen.
 */
export function ChatWorkingIndicator(): ReactElement {
  return (
    <div className="kore-chat-activity flex min-w-0 items-center text-text-muted">
      <ChatLiveLabel>Thinking</ChatLiveLabel>
    </div>
  )
}

/**
 * The model's reasoning: while it thinks, a live line naming what it is on
 * (the summary's newest heading); once it moves on, `Thought for 12s`,
 * folded, with the summary a tap away.
 */
export function ChatThinking({ part }: { part: ThinkingPart }): ReactElement {
  const [open, setOpen] = useState(false)
  const live = part.durationMs === null
  const text = part.text.trim()
  const label = live
    ? (thinkingHeadline(text) ?? 'Thinking')
    : thoughtForLabel(part.durationMs ?? 0)
  const Chevron = open ? ChevronDown : ChevronRight

  return (
    <div className="kore-chat-activity flex max-w-full min-w-0 flex-col gap-2 text-text-muted">
      {text === '' ? (
        <div className="flex min-w-0 items-center">
          {live ? <ChatLiveLabel>{label}</ChatLiveLabel> : <span>{label}</span>}
        </div>
      ) : (
        <button
          type="button"
          aria-expanded={open}
          onClick={() => setOpen(!open)}
          className="flex min-w-0 items-center gap-1 self-start rounded-md text-left hover:text-text"
        >
          {live ? (
            <ChatLiveLabel>{label}</ChatLiveLabel>
          ) : (
            <span className="truncate">{label}</span>
          )}
          <Chevron aria-hidden className="size-3.5 shrink-0" />
        </button>
      )}
      {open && text !== '' ? (
        // The preview's editor root inherits size and colour from here.
        <div className="kore-chat-thinking-text text-text-muted">
          <MarkdownPreview content={text} interactive={false} />
        </div>
      ) : null}
    </div>
  )
}

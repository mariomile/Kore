import type { ReactElement, ReactNode } from 'react'
import { Check, Undo } from '@/components/icons'
import type { ChatTurn, NoteEditDecision } from '@kore/core'
import { Button } from '@/components/ui/button'
import { useChatChange, type ChatChange } from './use-chat-change'

interface ChatChangeCardProps {
  toolCallId: string
  decision: NoteEditDecision
  /** The owning turn's status — the change lands once it settled. */
  turnStatus: ChatTurn['status']
  /** The card's accessible name (`Edited Atlas`, `Changed the icon of #book`…). */
  label: string
  /** The header line: the tool's glyph, the verb, and the target link. */
  header: ReactNode
  /** Write the change; a rejection shows its message on the card. */
  onApply: () => Promise<void>
  /** Write the change's inverse (Undo). */
  onUndo: () => Promise<void>
  children: ReactNode
}

/**
 * The card every change the chat makes shares — a note edit, a tag icon, a
 * schema, a note's type. The change lands by itself when the reply settles
 * and the card offers Undo ({@link useChatChange}); a change that could not
 * land shows why and offers to try again.
 */
export function ChatChangeCard({
  toolCallId,
  decision,
  turnStatus,
  label,
  header,
  onApply,
  onUndo,
  children,
}: ChatChangeCardProps): ReactElement {
  const change = useChatChange({ toolCallId, decision, turnStatus, apply: onApply, undo: onUndo })
  return (
    <div
      role="group"
      aria-label={label}
      className="mt-1 w-full max-w-full rounded-lg border border-border bg-surface-sunken p-2"
    >
      <div className="flex min-w-0 items-center gap-1.5 px-1 pb-1.5 text-xs text-text-muted">
        <p className="flex min-w-0 flex-1 items-center gap-1.5">{header}</p>
        <ChatChangeAction change={change} />
      </div>
      {children}
      {change.error !== null ? (
        <p role="alert" className="px-1 pt-1.5 text-xs text-destructive">
          {change.error}
        </p>
      ) : null}
    </div>
  )
}

/** The one action a change offers: Undo once it landed, Apply while it has not. */
export function ChatChangeAction({ change }: { change: ChatChange }): ReactElement | null {
  if (change.busy) {
    return <span className="shrink-0 text-2xs text-text-muted">Saving…</span>
  }
  if (change.undo !== null) {
    const undo = change.undo
    return (
      <Button
        type="button"
        size="xs"
        variant="ghost"
        className="shrink-0 rounded-full"
        onClick={(event) => {
          event.stopPropagation()
          undo()
        }}
      >
        <Undo aria-hidden />
        Undo
      </Button>
    )
  }
  if (change.apply !== null) {
    const apply = change.apply
    return (
      <Button
        type="button"
        size="xs"
        variant="outline"
        className="shrink-0 rounded-full"
        onClick={(event) => {
          event.stopPropagation()
          apply()
        }}
      >
        <Check aria-hidden />
        {change.retriesSave ? 'Retry save' : 'Apply'}
      </Button>
    )
  }
  return null
}

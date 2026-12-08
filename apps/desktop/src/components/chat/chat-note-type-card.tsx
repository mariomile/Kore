import type { MouseEvent, ReactElement } from 'react'
import { Hash } from '@/components/icons'
import { noteFileStem, type ChatTurn, type NoteToolResult } from '@kore/core'
import { useApplyNoteType } from '@/hooks/use-apply-note-type'
import { cn } from '@/lib/utils'
import { useRouter } from '@/routing/router'
import { ChatChangeCard } from './chat-change-card'

interface ChatNoteTypeCardProps {
  result: Extract<NoteToolResult, { tool: 'setNoteType' }>
  /** The owning turn's status — a decision is taken only once it settled. */
  turnStatus: ChatTurn['status']
  onOpen: (path: string, event: MouseEvent<HTMLButtonElement>) => void
}

/**
 * The card for one note type the chat set (the `set_note_type` tool): the
 * tag the note gains, or loses, inside the shared {@link ChatChangeCard}
 * shell. The membership lands through the Type field's own writer
 * (`useApplyNoteType`), re-checked against the note as it is now; Undo
 * writes the opposite membership the same way.
 */
export function ChatNoteTypeCard({
  result,
  turnStatus,
  onOpen,
}: ChatNoteTypeCardProps): ReactElement {
  const applyNoteType = useApplyNoteType()
  const { navigate } = useRouter()

  const verb =
    result.decision === 'accepted'
      ? result.remove
        ? 'Took a type off'
        : 'Set the type of'
      : result.decision === 'rejected'
        ? 'Undid the type of'
        : result.remove
          ? 'Type to take off'
          : 'New type for'

  return (
    <ChatChangeCard
      toolCallId={result.toolCallId}
      decision={result.decision}
      turnStatus={turnStatus}
      label={`${verb} ${noteFileStem(result.path)}`}
      header={
        <>
          <Hash aria-hidden className="size-3.5 shrink-0" />
          <span className="truncate">
            {verb}{' '}
            <button
              type="button"
              onClick={(event) => onOpen(result.path, event)}
              className="text-text-secondary underline-offset-2 hover:text-text hover:underline"
            >
              {noteFileStem(result.path)}
            </button>
          </span>
        </>
      }
      onApply={() => applyNoteType({ path: result.path, tag: result.tag, remove: result.remove })}
      onUndo={() => applyNoteType({ path: result.path, tag: result.tag, remove: !result.remove })}
    >
      <div
        className={cn(
          'flex items-center gap-2 rounded-md bg-surface px-2 py-1.5 text-xs',
          result.decision === 'rejected' && 'opacity-60',
        )}
      >
        <span className="shrink-0 text-text-muted">{result.remove ? 'Remove' : 'Add'}</span>
        <button
          type="button"
          onClick={() => navigate({ kind: 'allNotes', filter: { kind: 'tag', tag: result.tag } })}
          className={cn(
            'min-w-0 truncate rounded-full border border-border bg-surface-hover px-2 py-0.5 text-text-secondary hover:text-text',
            result.remove && 'line-through',
          )}
        >
          #{result.tag}
        </button>
      </div>
    </ChatChangeCard>
  )
}

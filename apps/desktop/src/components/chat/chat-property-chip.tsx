import type { MouseEvent, ReactElement } from 'react'
import { Pencil } from '@/components/icons'
import {
  formatPropertyPreview,
  type ChatTurn,
  type NoteToolCall,
  type NoteToolResult,
  type SetNotePropertyValue,
} from '@kore/core'
import { useWriteNoteProperties } from '@/lib/tags/use-commit-note-property'
import { ChipFrame } from './chat-chip-frame'
import { ChatChangeAction } from './chat-change-card'
import { useChatChange } from './use-chat-change'

interface SetPropertyChipProps {
  call: Extract<NoteToolCall, { tool: 'setProperty' }>
  result: Extract<NoteToolResult, { tool: 'setProperty' }> | null
  error: string | null | undefined
  pending: boolean
  turnStatus: ChatTurn['status']
  onOpen: (path: string, event: MouseEvent<HTMLButtonElement>) => void
}

/** The note link a property chip ends on, or the path and why the call failed. */
function PropertyTarget({
  path,
  failed,
  onOpen,
}: {
  path: string
  failed: string | null
  onOpen: SetPropertyChipProps['onOpen']
}): ReactElement {
  return failed === null ? (
    <button
      type="button"
      onClick={(event) => onOpen(path, event)}
      className="underline-offset-2 hover:text-text hover:underline"
    >
      {path}
    </button>
  ) : (
    <span>
      {path} — {failed}
    </span>
  )
}

/**
 * The `set_note_property` chip. A settled value is a change like the cards'
 * ({@link SetPropertyChange}); a pending or refused call stays a plain line.
 */
export function SetPropertyChip({
  call,
  result,
  error,
  pending,
  turnStatus,
  onOpen,
}: SetPropertyChipProps): ReactElement {
  const failed = error ?? null
  if (result !== null && failed === null) {
    return <SetPropertyChange call={call} result={result} turnStatus={turnStatus} onOpen={onOpen} />
  }
  return (
    <ChipFrame pending={pending} icon={<Pencil aria-hidden className="size-3.5" />} wrap>
      {failed === null ? 'Setting' : 'Couldn’t set'} {call.key} on{' '}
      <PropertyTarget path={call.path} failed={failed} onOpen={onOpen} />
    </ChipFrame>
  )
}

/**
 * One property the chat set: it lands when the reply settles and stays one
 * Undo away ({@link useChatChange}), which writes the value it replaced back
 * (`null` clears the key). A chip from before the tool reported that value
 * cannot be undone, so it offers no Undo.
 */
function SetPropertyChange({
  call,
  result,
  turnStatus,
  onOpen,
}: {
  call: SetPropertyChipProps['call']
  result: NonNullable<SetPropertyChipProps['result']>
  turnStatus: ChatTurn['status']
  onOpen: SetPropertyChipProps['onOpen']
}): ReactElement {
  const writeProperties = useWriteNoteProperties()
  const write = (value: SetNotePropertyValue): Promise<void> =>
    writeProperties(call.path, { [call.key]: value ?? undefined })
  const { previous } = result
  const change = useChatChange({
    toolCallId: result.toolCallId,
    decision: result.decision,
    turnStatus,
    apply: () => write(result.value),
    undo: previous === undefined ? null : () => write(previous),
  })
  const verb =
    result.decision === 'accepted' ? 'Set' : result.decision === 'rejected' ? 'Undid' : 'New'
  return (
    <ChipFrame pending={false} icon={<Pencil aria-hidden className="size-3.5" />} wrap>
      {verb} {call.key} → {formatPropertyPreview(result.value)} on{' '}
      <PropertyTarget path={call.path} failed={null} onOpen={onOpen} />{' '}
      <ChatChangeAction change={change} />
      {change.error !== null ? <span className="text-destructive"> — {change.error}</span> : null}
    </ChipFrame>
  )
}

import { useEffect, useRef, useState } from 'react'
import { errorMessage, type ChatTurn, type NoteEditDecision } from '@kore/core'
import { NoteSaveRetryError } from '@/editor/note-save-retry-error'
import type { NoteEditDecisionRecorder } from '@/providers/chat-context'
import { useChatSession } from '@/providers/chat-provider'

/**
 * Changes whose write is in flight, by tool call. Module-wide rather than
 * per component: a card remounted mid-write (switch away and back) still
 * reads as busy, and must not run the same write twice.
 */
const inFlight = new Set<string>()
const pendingSaveRetries = new Map<string, NoteSaveRetryError>()

export interface ChatChangeOptions {
  toolCallId: string
  decision: NoteEditDecision
  /** The owning turn's status — a change lands only once the turn settled. */
  turnStatus: ChatTurn['status']
  /** Write the change. Rejects with a message the card shows. */
  apply: () => Promise<void>
  /**
   * Write the change's inverse, refusing when the target moved on since;
   * null when the change cannot be taken back.
   */
  undo: (() => Promise<void>) | null
}

export interface ChatChange {
  busy: boolean
  /** The last write's failure, shown under the change. */
  error: string | null
  /** Retry a change that has not landed (a failed write, or an older pending proposal). */
  apply: (() => void) | null
  /** Take back a change that landed. */
  undo: (() => void) | null
  /** The failed write saved the note but not the file: the retry saves again. */
  retriesSave: boolean
}

/**
 * The life of one change the chat made: it lands by itself as soon as the
 * reply that made it settles (agents write directly — no review step), and
 * stays one Undo away. The decision persists with the turn, so a restored
 * conversation shows what happened and never applies a change twice; only a
 * change that arrived in this session applies on its own. A write waits for
 * the turn to settle because the stream's settle-time save would overwrite
 * a decision recorded into a streaming turn.
 */
export function useChatChange({
  toolCallId,
  decision,
  turnStatus,
  apply,
  undo,
}: ChatChangeOptions): ChatChange {
  const { bindNoteEditDecision } = useChatSession()
  const sawStreaming = useRef(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(
    () => pendingSaveRetries.get(toolCallId)?.message ?? null,
  )
  const settled = turnStatus === 'done' && !busy

  /**
   * Take the change's decision slot, binding its recorder. The check is
   * synchronous, so a second press landing before React re-renders `busy`
   * finds the slot taken.
   */
  function claim(): NoteEditDecisionRecorder | null {
    if (!settled || inFlight.has(toolCallId)) {
      return null
    }
    // Bind the decision's home before any write: a conversation switch or
    // New chat mid-write must not leave a written change recorded otherwise.
    const record = bindNoteEditDecision(toolCallId)
    if (record !== null) {
      inFlight.add(toolCallId)
    }
    return record
  }

  async function run(
    write: () => Promise<void>,
    outcome: Exclude<NoteEditDecision, 'pending'>,
  ): Promise<void> {
    const record = claim()
    if (record === null) {
      return
    }
    setBusy(true)
    setError(null)
    try {
      await write()
      pendingSaveRetries.delete(toolCallId)
      record(outcome)
    } catch (cause) {
      if (cause instanceof NoteSaveRetryError) {
        pendingSaveRetries.set(toolCallId, cause)
      }
      setError(errorMessage(cause))
    } finally {
      inFlight.delete(toolCallId)
      setBusy(false)
    }
  }

  function applyNow(): void {
    const retry = pendingSaveRetries.get(toolCallId)
    void run(retry === undefined ? apply : () => retry.retrySave(), 'accepted')
  }

  // Land a change that arrived in this session as soon as its reply settles;
  // a restored conversation's old pending change waits for a press instead.
  useEffect(() => {
    if (turnStatus === 'streaming') {
      sawStreaming.current = true
      return
    }
    if (turnStatus !== 'done' || !sawStreaming.current || decision !== 'pending') {
      return
    }
    // A tick later: child effects run before the provider's, so its turn
    // ref (what the decision binds to) only reads the settled turn then.
    const timer = setTimeout(() => {
      sawStreaming.current = false
      applyNow()
    }, 0)
    return () => clearTimeout(timer)
    // Runs on the turn settling, once; the write closes over this render.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [turnStatus, decision])

  const retriesSave = pendingSaveRetries.has(toolCallId)
  return {
    busy,
    error,
    apply: decision === 'pending' && settled ? applyNow : null,
    // A note saved in the editor but not on disk is already changed there;
    // undoing it before the save lands would race the retry.
    undo:
      undo !== null && decision === 'accepted' && settled && !retriesSave
        ? () => void run(undo, 'rejected')
        : null,
    retriesSave,
  }
}

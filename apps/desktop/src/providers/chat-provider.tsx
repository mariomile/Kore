import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactElement,
  type ReactNode,
} from 'react'
import {
  chatProviderCanSteer,
  deleteChatAttachmentFiles,
  deleteChatConversation,
  renameChatConversation,
  errorMessage,
  hasBridge,
  loadChatMessages,
  resolveChatModel,
  settleNoteEdit as settleNoteEditParts,
  type AiProviderConfig,
  type ChatConversation,
  type ChatFocusNote,
  type ChatModelSelection,
  type ChatTurn,
  type GraphInfo,
} from '@kore/core'
import { toast } from '@/components/ui/toast'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useChatModelOptions } from '@/hooks/use-chat-model-options'
import { useOwnMcp } from '@/hooks/use-own-mcp'
import { toChatAttachment, type ChatAttachment } from '@/lib/chat-attachments'
import { emitChatConversationDeleted } from '@/lib/chat-events'
import { isNativeShell } from '@/lib/platform'
import { invalidateChatQueries } from '@/lib/query-client'
import {
  ChatContext,
  type ChatContextValue,
  type ChatStatus,
  type NoteEditDecisionRecorder,
  type QueuedChatMessage,
} from '@/providers/chat-context'
import {
  deliverChatTurn,
  persistChatTurn,
  type ActiveSend,
} from '@/providers/chat-provider-deliver'
import { useGraph } from '@/providers/graph-provider'
import { conversationTitle } from '@/providers/chat-title'
import { useSettings } from '@/providers/settings-provider'
import { useChatConversationRestore } from '@/providers/use-chat-conversation-restore'

/**
 * One chat session per open graph (Plan 10): the conversation lives here, not
 * in the screen, so navigating away and back keeps it. The state is just
 * {@link ChatTurn}s — what each turn renders and what it contributed to the
 * model history are one record, and the history a new turn resends is derived
 * from them.
 *
 * Conversations persist to the graph's index DB (`@kore/core`'s chat
 * store): each turn is saved when sent (the user half) and again when it
 * settles, so a relaunch restores the conversation exactly. On mount the
 * latest conversation is resumed unless it has been idle past
 * {@link CHAT_IDLE_CUTOFF_MS} — then a fresh one starts and the old one stays
 * in the history. Persistence is best-effort: a failed save logs and the
 * in-memory conversation carries on.
 */

export { useChatSession, useOptionalChatSession, type ChatStatus } from '@/providers/chat-context'

interface ChatProviderProps {
  /** The open graph — names the prompt's overview block. */
  graph: GraphInfo
  children: ReactNode
}

export function ChatProvider({ graph, children }: ChatProviderProps): ReactElement {
  const { settings, updateSettings } = useSettings()
  const { indexGeneration } = useGraph()
  const bridgeReady = useBridgeReady()
  const [turns, setTurns] = useState<ChatTurn[]>([])
  const [draft, setDraft] = useState('')
  const [attachments, setAttachments] = useState<ChatAttachment[]>([])
  const [conversationId, setConversationId] = useState<string>(() => crypto.randomUUID())
  // Extra instructions for THIS conversation, layered on the global system
  // prompt. Session state by design: the chat store's schema stays untouched,
  // and a restored conversation starts from the global prompt alone.
  const [instructions, setInstructions] = useState('')
  // Whether THIS conversation may use the configured MCP servers in read-only
  // chat. Session state like `instructions` by design: never persisted, reset
  // by New chat and by opening a past conversation, so tools are re-armed
  // only by an explicit user action each time.
  const [chatTools, setChatTools] = useState(false)
  // The notes THIS conversation is focused on; session state like
  // `instructions`, so a restored conversation starts on the whole vault.
  const [focusNotes, setFocusNotes] = useState<ChatFocusNote[]>([])
  // Messages composed while a turn streams, waiting to ride after it. Ref
  // and state move together through `setQueue`: the auto-drain fires from a
  // stream's `finally`, which can run before React has re-rendered state.
  const queuedRef = useRef<QueuedChatMessage[]>([])
  const [queued, setQueued] = useState<QueuedChatMessage[]>([])
  const setQueue = useCallback((next: QueuedChatMessage[]) => {
    queuedRef.current = next
    setQueued(next)
  }, [])

  const status: ChatStatus = turns.at(-1)?.status === 'streaming' ? 'streaming' : 'idle'

  const providers = settings.aiProviders
  const modelOptions = useChatModelOptions(providers)
  // The picker's choice lives in the settings document, not session state, so
  // the model used last is the one the next session starts on.
  const activeModel = resolveChatModel(
    { providers, defaultProviderId: settings.defaultAiProviderId },
    settings.chatModelSelection,
  )
  // While a turn streams, what Enter does is decided by the engine running
  // it — the picker can change mid-turn without affecting that run — so the
  // promise the composer makes follows the live turn, not the picker.
  const [liveCanSteer, setLiveCanSteer] = useState(false)
  const canSteer =
    status === 'streaming'
      ? liveCanSteer
      : activeModel !== null && chatProviderCanSteer(activeModel.provider)

  // Read at call time, not captured: send() can fire long after the render
  // that created it.
  const turnsRef = useRef(turns)
  const attachmentsRef = useRef(attachments)
  const activeModelRef = useRef<AiProviderConfig | null>(activeModel)
  const conversationIdRef = useRef(conversationId)
  const generationRef = useRef<number | null>(indexGeneration)
  const semanticSearchEnabled = settings.semanticSearchEnabled
  const semanticSearchEnabledRef = useRef(semanticSearchEnabled)
  const chatSystemPromptRef = useRef(settings.chatSystemPrompt)
  const chatModeRef = useRef(settings.chatMode)
  const activeAgentProfileRef = useRef(settings.activeAgentProfile)
  const memoryWriteApprovalRef = useRef(settings.memoryWriteApproval)
  const mcpServersRef = useRef(settings.mcpServers)
  const ownMcp = useOwnMcp().enabled
  const ownMcpRef = useRef(ownMcp)
  const instructionsRef = useRef(instructions)
  const chatToolsRef = useRef(chatTools)
  const focusNotesRef = useRef(focusNotes)
  useEffect(() => {
    turnsRef.current = turns
    attachmentsRef.current = attachments
    activeModelRef.current = activeModel
    conversationIdRef.current = conversationId
    generationRef.current = indexGeneration
    semanticSearchEnabledRef.current = semanticSearchEnabled
    chatSystemPromptRef.current = settings.chatSystemPrompt
    chatModeRef.current = settings.chatMode
    activeAgentProfileRef.current = settings.activeAgentProfile
    memoryWriteApprovalRef.current = settings.memoryWriteApproval
    mcpServersRef.current = settings.mcpServers
    ownMcpRef.current = ownMcp
    instructionsRef.current = instructions
    chatToolsRef.current = chatTools
    focusNotesRef.current = focusNotes
  })

  // The in-flight send, tracked synchronously — the no-concurrent-sends
  // guard can't ride on rendered state, which only reflects a send after
  // the next render. `session` ties a send to its conversation: New chat
  // bumps the counter, so a detached send winding down no longer counts as
  // "this conversation is busy" and never clears a successor's slot.
  const sessionRef = useRef(0)
  const activeSendRef = useRef<ActiveSend | null>(null)
  // The session of the most recent send — unlike `activeSendRef` this is not
  // cleared when the turn settles, so a pending conversation switch can tell
  // that the on-screen conversation received a message even after the stream
  // finished.
  const lastSendSessionRef = useRef(-1)

  // Conversations deleted this session: a settle-time save landing after its
  // conversation was deleted would re-create the row via the upsert.
  const deletedConversationsRef = useRef(new Set<string>())
  // The tail of each conversation's save chain. Saves are serialized per
  // conversation so a delete can wait for in-flight saves to land first —
  // two independent IPC commands carry no ordering guarantee in Rust.
  const pendingSavesRef = useRef(new Map<string, Promise<void>>())

  // The workspace tree is keyed by graph root, so switching graphs unmounts
  // this provider — an in-flight turn must die with it, or its tools would
  // keep reading whichever graph Rust has open *now* and ship that content
  // to the provider under the old conversation.
  useEffect(() => {
    return () => {
      activeSendRef.current?.controller.abort()
    }
  }, [])

  // Persist one turn into its conversation, best-effort — see persistChatTurn.
  const persistTurn = useCallback(
    (conversation: ChatConversation, turn: ChatTurn, createdMs: number) => {
      persistChatTurn(
        { generationRef, deletedConversationsRef, pendingSavesRef },
        conversation,
        turn,
        createdMs,
      )
    },
    [],
  )

  useChatConversationRestore({
    bridgeReady,
    indexGeneration,
    sessionRef,
    turnsRef,
    setConversationId,
    setTurns,
  })

  // Self-reference for the auto-drain: `deliver`'s finally hands the next
  // queued message back to `deliver` itself, which a useCallback closure
  // can't name directly.
  const deliverRef = useRef<((text: string, attached: ChatAttachment[]) => Promise<void>) | null>(
    null,
  )

  /** Run one user message as a streaming turn. Callers guard the busy slot. */
  const deliver = useCallback(
    (trimmed: string, attached: ChatAttachment[]): Promise<void> =>
      deliverChatTurn(
        {
          graph,
          activeModelRef,
          activeSendRef,
          sessionRef,
          lastSendSessionRef,
          turnsRef,
          conversationIdRef,
          generationRef,
          instructionsRef,
          focusNotesRef,
          chatSystemPromptRef,
          chatModeRef,
          chatToolsRef,
          activeAgentProfileRef,
          memoryWriteApprovalRef,
          mcpServersRef,
          ownMcpRef,
          semanticSearchEnabledRef,
          queuedRef,
          deliverRef,
          setTurns,
          setQueue,
          setLiveCanSteer,
          persistTurn,
        },
        trimmed,
        attached,
      ),
    [graph.name, persistTurn, setQueue],
  )
  useEffect(() => {
    deliverRef.current = deliver
  }, [deliver])

  /** Park one message for after the streaming turn (or via its card). */
  const enqueue = useCallback(
    (text: string, attached: ChatAttachment[]) => {
      setQueue([...queuedRef.current, { id: crypto.randomUUID(), text, attachments: attached }])
    },
    [setQueue],
  )

  const queue = useCallback(
    async (text: string): Promise<void> => {
      const trimmed = text.trim()
      const attached = attachmentsRef.current
      if ((trimmed === '' && attached.length === 0) || activeModelRef.current === null) {
        return
      }
      // The composer clears on both paths — an enqueued message has left
      // the textarea just as surely as a delivered one.
      setDraft('')
      setAttachments([])
      if (activeSendRef.current?.session === sessionRef.current) {
        enqueue(trimmed, attached)
        return
      }
      await deliver(trimmed, attached)
    },
    [deliver, enqueue],
  )

  const send = useCallback(
    async (text: string): Promise<void> => {
      const trimmed = text.trim()
      const attached = attachmentsRef.current
      const active = activeSendRef.current
      // Steering carries text alone — an image rides the queue instead,
      // and so does a message for a queue-only engine.
      if (
        trimmed === '' ||
        attached.length > 0 ||
        active === null ||
        active.session !== sessionRef.current ||
        active.steer === undefined
      ) {
        await queue(text)
        return
      }
      setDraft('')
      try {
        await active.steer(trimmed)
      } catch {
        // The run settled or stopped before taking the message — it queues
        // like any busy-time send would have, but only in the conversation
        // it was typed into: after New chat or a switch it is let go, as
        // the queue itself is.
        if (sessionRef.current === active.session) {
          enqueue(trimmed, [])
        }
      }
    },
    [enqueue, queue],
  )

  const removeQueued = useCallback(
    (id: string) => {
      setQueue(queuedRef.current.filter((entry) => entry.id !== id))
    },
    [setQueue],
  )

  const sendQueuedNow = useCallback(
    async (id: string): Promise<void> => {
      if (activeSendRef.current?.session === sessionRef.current) {
        return
      }
      const entry = queuedRef.current.find((candidate) => candidate.id === id)
      if (entry === undefined) {
        return
      }
      setQueue(queuedRef.current.filter((candidate) => candidate.id !== id))
      await deliver(entry.text, entry.attachments)
    },
    [deliver, setQueue],
  )

  const stop = useCallback(() => {
    activeSendRef.current?.controller.abort()
  }, [])

  // The latest persisted copy of every turn that took a note-edit decision,
  // by id, so a decision recorded after the turn left the screen persists on
  // top of every earlier one instead of the pre-switch snapshot.
  const detachedTurnsRef = useRef(new Map<string, ChatTurn>())

  const bindNoteEditDecision = useCallback(
    (toolCallId: string): NoteEditDecisionRecorder | null => {
      const bound = turnsRef.current.find((candidate) =>
        candidate.parts.some((part) => part.kind === 'tool' && part.call.toolCallId === toolCallId),
      )
      // Only a settled turn takes a decision: the card holds its buttons
      // while a turn streams, because the stream's settle-time save would
      // overwrite a decision recorded into the parts underneath it.
      if (bound === undefined || bound.status !== 'done') {
        return null
      }
      const conversationId = conversationIdRef.current
      const title = conversationTitle(turnsRef.current[0]?.userText ?? '')
      return (decision) => {
        const settle = (turn: ChatTurn): ChatTurn => ({
          ...turn,
          parts: settleNoteEditParts(turn.parts, toolCallId, decision),
        })
        // The on-screen copy updates functionally, so a turn still streaming
        // alongside keeps every queued update; the ref advances in step so a
        // second decision on the same turn persists both.
        turnsRef.current = turnsRef.current.map((turn) =>
          turn.id === bound.id ? settle(turn) : turn,
        )
        setTurns((current) => current.map((turn) => (turn.id === bound.id ? settle(turn) : turn)))
        // Persist the freshest copy: the live one while the conversation is
        // still on screen; otherwise the user switched away during the write,
        // and the decision still belongs to that row — settled on top of any
        // earlier off-screen decision on the same turn, never on the stale
        // bound snapshot alone.
        const live = turnsRef.current.find((turn) => turn.id === bound.id)
        const detached = detachedTurnsRef.current
        const persisted = live ?? settle(detached.get(bound.id) ?? bound)
        // Always the copy just persisted, on screen or not, so an on-screen
        // decision is never undone by a later off-screen one.
        detached.set(bound.id, persisted)
        // Re-saving an existing row rewrites its parts alone (the conversation
        // upsert only bumps updated_ms), so the timestamps here never land.
        const now = Date.now()
        persistTurn({ id: conversationId, title, createdMs: now, updatedMs: now }, persisted, now)
      }
    },
    [persistTurn],
  )

  const newChat = useCallback((): string => {
    activeSendRef.current?.controller.abort()
    sessionRef.current += 1
    setTurns([])
    setAttachments([])
    setInstructions('')
    setFocusNotes([])
    setChatTools(false)
    setQueue([])
    const nextConversationId = crypto.randomUUID()
    conversationIdRef.current = nextConversationId
    setConversationId(nextConversationId)
    return nextConversationId
  }, [setQueue])

  const openConversation = useCallback(
    async (id: string): Promise<void> => {
      if (id === conversationIdRef.current) {
        return
      }
      activeSendRef.current?.controller.abort()
      sessionRef.current += 1
      const session = sessionRef.current
      setAttachments([])
      setInstructions('')
      setFocusNotes([])
      setChatTools(false)
      setQueue([])
      try {
        const restored = await loadChatMessages(id)
        // Superseded by another switch or New chat — or by a send: a message
        // composed while the rows loaded belongs to the conversation that was
        // on screen, so the user's turn must not be swapped out from under it.
        // Checked via the last send's session (not the in-flight slot, which
        // is cleared on settle) — a turn that finished streaming before the
        // rows arrived still anchors the switch to the conversation it's in.
        if (session !== sessionRef.current || lastSendSessionRef.current === session) {
          return
        }
        setConversationId(id)
        setTurns(restored)
      } catch (cause) {
        console.error('chat: opening the conversation failed:', errorMessage(cause))
      }
    },
    [setQueue],
  )

  const deleteConversation = useCallback(
    async (id: string): Promise<void> => {
      if (deletedConversationsRef.current.has(id)) {
        return
      }
      const generation = generationRef.current
      if (hasBridge() && generation !== null) {
        // Put deletion IN the save chain, not just after a snapshot of it.
        // Saves arriving during deletion wait for its outcome: on success
        // their existing execution-time guard skips them; on failure they
        // still persist. Never mark a conversation deleted before the DB
        // accepts it, or a failed delete can silently discard a settled turn.
        const queue = pendingSavesRef.current
        const deletion = (queue.get(id) ?? Promise.resolve()).then(async () => {
          if (deletedConversationsRef.current.has(id)) {
            return
          }
          await deleteChatConversation(id, generation)
          deletedConversationsRef.current.add(id)
        })
        // Save-chain tails never reject. The caller below owns the error;
        // queued saves must not inherit a failed deletion as a failed save.
        queue.set(
          id,
          deletion.catch(() => {}),
        )
        try {
          await deletion
        } catch (cause) {
          console.error('chat: deleting the conversation failed:', errorMessage(cause))
          toast.add({
            type: 'error',
            title: "Couldn't delete the conversation",
            description: errorMessage(cause),
          })
          return // keep the history, attachment files, and active conversation
        }
        // The conversation's attachment files go with its rows; failing to
        // sweep them leaves orphan images, not broken chat state (and the
        // dev bridge has no files to sweep).
        if (isNativeShell()) {
          await deleteChatAttachmentFiles(id, generation).catch((cause: unknown) => {
            console.error('chat: deleting attachment files failed:', errorMessage(cause))
          })
        }
        invalidateChatQueries()
      } else {
        deletedConversationsRef.current.add(id)
      }
      if (id === conversationIdRef.current) {
        newChat()
      }
      emitChatConversationDeleted(id)
    },
    [newChat],
  )

  const renameConversation = useCallback(async (id: string, title: string): Promise<void> => {
    const generation = generationRef.current
    if (!hasBridge() || generation === null || deletedConversationsRef.current.has(id)) {
      return
    }
    const queue = pendingSavesRef.current
    const rename = (queue.get(id) ?? Promise.resolve()).then(() =>
      renameChatConversation(id, title, generation),
    )
    queue.set(
      id,
      rename.catch(() => {}),
    )
    try {
      await rename
    } catch (cause) {
      toast.add({
        type: 'error',
        title: "Couldn't rename the conversation",
        description: errorMessage(cause),
      })
      return
    }
    invalidateChatQueries()
  }, [])

  const selectModel = useCallback(
    (next: ChatModelSelection | null) => {
      updateSettings({ chatModelSelection: next })
    },
    [updateSettings],
  )

  const attachFiles = useCallback(async (files: File[]): Promise<void> => {
    // Reading files is async: a drop still in flight when New chat clears
    // the session must not land in the fresh composer afterwards.
    const session = sessionRef.current
    const results = await Promise.allSettled(files.map(toChatAttachment))
    if (session !== sessionRef.current) {
      return
    }
    const queued: ChatAttachment[] = []
    for (const result of results) {
      if (result.status === 'fulfilled') {
        queued.push(result.value)
      } else {
        toast.add({
          type: 'error',
          title: "Couldn't attach the file",
          description: errorMessage(result.reason),
        })
      }
    }
    setAttachments((current) => [...current, ...queued])
  }, [])

  const removeAttachment = useCallback((id: string) => {
    setAttachments((current) => current.filter((attachment) => attachment.id !== id))
  }, [])

  const value = useMemo<ChatContextValue>(
    () => ({
      turns,
      status,
      providers,
      modelOptions,
      activeModel,
      selectModel,
      draft,
      setDraft,
      attachments,
      attachFiles,
      removeAttachment,
      send,
      canSteer,
      queue,
      queued,
      removeQueued,
      sendQueuedNow,
      stop,
      bindNoteEditDecision,
      newChat,
      instructions,
      setInstructions,
      focusNotes,
      setFocusNotes,
      chatTools,
      setChatTools,
      activeConversationId: conversationId,
      openConversation,
      deleteConversation,
      renameConversation,
    }),
    [
      turns,
      status,
      providers,
      modelOptions,
      activeModel,
      selectModel,
      draft,
      attachments,
      attachFiles,
      removeAttachment,
      send,
      canSteer,
      queue,
      queued,
      removeQueued,
      sendQueuedNow,
      stop,
      bindNoteEditDecision,
      newChat,
      instructions,
      focusNotes,
      chatTools,
      conversationId,
      openConversation,
      deleteConversation,
      renameConversation,
    ],
  )
  return <ChatContext value={value}>{children}</ChatContext>
}

import { useQuery } from '@tanstack/react-query'
import { listChatConversations, type ChatConversation } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { CHAT_QUERY_SCOPE } from '@/lib/query-client'
import { useChatSession } from '@/providers/chat-provider'
import { conversationTitle } from '@/providers/chat-title'
import { useGraph } from '@/providers/graph-provider'

interface ChatConversations {
  /** Whether the index is open, so history can be read at all. */
  ready: boolean
  /** Persisted conversations, newest first; `undefined` while loading. */
  conversations: readonly ChatConversation[] | undefined
}

/**
 * The persisted conversations, newest first. One query for every surface
 * that lists them (the conversation menu, the iPhone history sheet), kept
 * fresh by `invalidateChatQueries` after each save, rename, and delete.
 */
export function useChatConversations(enabled = true): ChatConversations {
  const { graph, indexGeneration } = useGraph()
  const bridgeReady = useBridgeReady()
  const ready = bridgeReady && indexGeneration !== null
  const { data } = useQuery({
    // The graph root is part of the key: conversations belong to one graph,
    // and a graph switch must never serve the previous graph's cached list.
    queryKey: [CHAT_QUERY_SCOPE, 'conversations', graph?.root],
    queryFn: () => listChatConversations(),
    enabled: ready && enabled,
  })
  return { ready, conversations: data }
}

/**
 * The open conversation's name: its stored title (which a rename changes),
 * else the first message's, else "New chat" while nothing has been sent.
 */
export function useActiveConversationTitle(): string {
  const { turns, activeConversationId } = useChatSession()
  const { conversations } = useChatConversations()
  const stored = conversations?.find((conversation) => conversation.id === activeConversationId)
  return stored?.title ?? conversationTitle(turns[0]?.userText ?? '')
}

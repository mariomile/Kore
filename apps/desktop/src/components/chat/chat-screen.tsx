import type { ReactElement } from 'react'
import { Chat } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { attachableFilesFrom } from '@/lib/chat-attachments'
import { useChatSession } from '@/providers/chat-provider'
import { settingsRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { ChatHeader } from './chat-header'
import { ChatInput } from './chat-input'
import { ChatTurnList } from './chat-turn-list'

interface ChatScreenProps {
  /** Whether the composer takes focus on mount — see {@link ChatInput}. */
  autoFocus?: boolean
  /** Whether to show the conversation header; a host with its own header (the Details "Ask") hides it. */
  header?: boolean
}

/**
 * The dedicated chat view (Plan 10, revised: a full route, not a side panel).
 * Read-only first wave: the assistant answers questions grounded in the
 * graph via search/read tools and cites notes as wiki links — it never
 * writes. With no AI provider configured the view is one call-to-action into
 * Settings; the conversation itself lives in {@link useChatSession}, so
 * navigating away and back keeps it.
 *
 * The whole view accepts dropped files (images, PDFs, text files) — aiming for the composer exactly
 * shouldn't be required — and queues them as the next message's attachments.
 */
export function ChatScreen({
  autoFocus = true,
  header = true,
}: ChatScreenProps = {}): ReactElement {
  const { providers, attachFiles } = useChatSession()
  const { navigate } = useRouter()

  if (providers.length === 0) {
    return (
      <div className="flex h-full items-center justify-center px-6">
        <div className="flex max-w-sm flex-col items-center text-center">
          <Chat aria-hidden className="size-8 text-text-muted" />
          <h2 className="mt-4 text-lg font-semibold text-text">Chat with your notes</h2>
          <p className="mt-2 text-sm text-text-muted">
            Add an AI provider to start chatting. Kore calls the provider directly with your own key
            — it stays in the system keychain, and private notes are never sent.
          </p>
          <Button className="mt-5" onClick={() => navigate(settingsRoute('ai'))}>
            Add an AI provider
          </Button>
        </div>
      </div>
    )
  }

  return (
    <div
      className="relative flex h-full min-h-0 flex-col"
      onDragOver={(event) => {
        if (event.dataTransfer.types.includes('Files')) {
          event.preventDefault()
        }
      }}
      onDrop={(event) => {
        if (event.dataTransfer.files.length === 0) {
          return
        }
        // Claim every file drop, matching or not: the webview's default for
        // an unhandled file is to navigate to it, replacing the app.
        event.preventDefault()
        const files = attachableFilesFrom(event.dataTransfer)
        if (files.length > 0) {
          void attachFiles(files)
        }
      }}
    >
      {header ? <ChatHeader /> : null}
      <ChatTurnList />
      <ChatInput autoFocus={autoFocus} />
    </div>
  )
}

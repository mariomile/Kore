import { useState, type ReactElement } from 'react'
import { Menu, Plus } from '@/components/icons'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { Button } from '@/components/ui/button'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { keybindingFor } from '@/lib/commands/app-commands'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useChatSession } from '@/providers/chat-provider'
import { useGraph } from '@/providers/graph-provider'
import { ChatConversationMenu } from './chat-conversation-menu'
import { ChatInstructionsMenu } from './chat-instructions-menu'
import { ChatTitle } from './chat-title'

const NEW_CHAT_BINDING = keybindingFor('chat.new')

/**
 * The chat's top bar, the iPhone sheet's arrangement in desktop sizes: the
 * conversation menu and the conversation's name lead (recent chats, then
 * new, rename, copy, save as note, delete), instructions and new chat
 * trail.
 *
 * The bar carries no rule under it: a hairline across the card cuts the
 * panel in two on the dark themes this app is built around.
 */
export function ChatHeader(): ReactElement {
  const { turns, status, newChat } = useChatSession()
  const { indexGeneration } = useGraph()
  const bridgeReady = useBridgeReady()
  const [renaming, setRenaming] = useState(false)
  const streaming = status === 'streaming'
  const historyReady = bridgeReady && indexGeneration !== null

  return (
    <header className="clear-pane-corner flex h-10 flex-none items-center gap-1 px-2.5">
      {historyReady ? (
        <ChatConversationMenu
          onRename={() => setRenaming(true)}
          trigger={
            <Button variant="ghost" size="icon-sm" aria-label="Chat menu">
              <Menu aria-hidden />
            </Button>
          }
        />
      ) : null}
      <ChatTitle
        renaming={renaming}
        onRenamed={() => setRenaming(false)}
        className="min-w-0 flex-1 px-1 text-[13px] font-medium text-text-secondary"
      />
      <ChatInstructionsMenu />
      {turns.length > 0 ? (
        <Tooltip>
          <TooltipTrigger
            render={
              <Button
                variant="ghost"
                size="icon-sm"
                aria-label="New chat"
                disabled={streaming}
                onClick={newChat}
              >
                <Plus aria-hidden />
              </Button>
            }
          />
          <TooltipContent side="bottom">
            New chat {NEW_CHAT_BINDING ? <ShortcutKeys binding={NEW_CHAT_BINDING} /> : null}
          </TooltipContent>
        </Tooltip>
      ) : null}
    </header>
  )
}

import { useRef, useState, type ComponentProps, type ReactElement } from 'react'
import { Chat, Close, Menu } from '@/components/icons'
import { ChatConversationMenu } from '@/components/chat/chat-conversation-menu'
import { ChatTitle } from '@/components/chat/chat-title'
import { ChatTurnList } from '@/components/chat/chat-turn-list'
import { Button } from '@/components/ui/button'
import { cn } from '@/lib/utils'
import { MobileChatComposer } from '@/mobile/chat-composer'
import { MobileChatSuggestions } from '@/mobile/chat-suggestions'
import { useBarHeightVar } from '@/mobile/use-bar-height'
import { useChatSession } from '@/providers/chat-provider'
import { settingsRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'

/**
 * The Chat sheet (Plan 23): desktop's dedicated chat view, presented over
 * whatever screen it was opened from (MobileStack grows it out of the tab
 * bar's Chat button and shrinks it back on close). The transcript reuses
 * desktop's turn components wholesale (tool chips, settled-markdown
 * citations that navigate), over a mobile composer. The conversation and
 * draft live in {@link useChatSession} above the screen, so closing the
 * sheet and opening it again loses nothing. An empty conversation offers starter questions
 * ({@link MobileChatSuggestions}). With no AI provider configured the tab is one
 * call-to-action into Settings, where keys are added per device.
 */
export function MobileChat(): ReactElement {
  const { providers, turns } = useChatSession()
  const { navigate, back, canBack } = useRouter()
  const { scopeRef, barRef } = useBarHeightVar('--mobile-header-height')
  const [renaming, setRenaming] = useState(false)
  const composerInputRef = useRef<HTMLTextAreaElement | null>(null)
  const hasProvider = providers.length > 0
  const close = (): void => {
    if (canBack) {
      back()
    } else {
      navigate({ kind: 'today' })
    }
  }

  return (
    <div ref={scopeRef} className="relative flex h-full w-full flex-col">
      {/* Craft-style floating header: three capsules over the content, no
          bar and no rule under it. The menu leads (recent conversations and
          everything that acts on this one), the conversation's name sits in
          the middle, close trails. The side slots keep their width when
          empty, so the title pill never shifts off center. */}
      <header
        ref={barRef}
        className="mobile-pill-header pointer-events-none absolute inset-x-0 top-0 z-30 px-3 pt-3"
      >
        <div className="grid h-12 grid-cols-[2.75rem_minmax(0,1fr)_2.75rem] items-center gap-3">
          {hasProvider ? (
            <ChatConversationMenu
              touch
              onRename={() => setRenaming(true)}
              trigger={
                <HeaderPillButton aria-label="Chat menu">
                  <Menu aria-hidden className="size-5" />
                </HeaderPillButton>
              }
            />
          ) : (
            <span aria-hidden />
          )}
          <h1 className="mobile-nav-capsule flex h-11 max-w-full min-w-0 items-center justify-self-center px-4 text-base font-semibold text-text">
            {hasProvider ? (
              <ChatTitle
                renaming={renaming}
                onRenamed={() => setRenaming(false)}
                className="text-center"
              />
            ) : (
              'Chat'
            )}
          </h1>
          <HeaderPillButton aria-label="Close chat" onClick={close}>
            <Close aria-hidden className="size-5" />
          </HeaderPillButton>
        </div>
      </header>
      {hasProvider ? (
        <div className="relative flex min-h-0 flex-1 flex-col">
          {turns.length > 0 ? (
            <ChatTurnList />
          ) : (
            <MobileChatSuggestions onPromptPicked={() => composerInputRef.current?.focus()} />
          )}
          <MobileChatComposer textareaRef={composerInputRef} />
        </div>
      ) : (
        <div className="flex flex-1 items-center justify-center px-6">
          <div className="flex max-w-sm flex-col items-center text-center">
            <Chat aria-hidden className="size-8 text-text-muted" />
            <h2 className="mt-4 text-lg font-semibold text-text">Chat with your notes</h2>
            <p className="mt-2 text-sm text-text-muted">
              Add an AI provider to start chatting. Kore calls the provider directly with your own
              key — it stays in the device keychain, and private notes are never sent.
            </p>
            <Button className="mt-5" onClick={() => navigate(settingsRoute('ai'))}>
              Add an AI provider
            </Button>
          </div>
        </div>
      )}
    </div>
  )
}

/**
 * A 44pt round capsule in the header, the tab bar's glass recipe. Spreads
 * its props so it can be a menu trigger's `render` element.
 */
function HeaderPillButton({ className, ...props }: ComponentProps<'button'>): ReactElement {
  return (
    <button
      type="button"
      {...props}
      className={cn(
        'mobile-nav-capsule flex size-11 items-center justify-center text-text transition-transform duration-150 ease-swift active:scale-90 motion-reduce:transition-none',
        className,
      )}
    />
  )
}

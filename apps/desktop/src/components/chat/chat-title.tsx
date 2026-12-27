import { useState, type ReactElement } from 'react'
import { getIsComposing } from '@meowdown/core'
import { cn } from '@/lib/utils'
import { useChatSession } from '@/providers/chat-provider'
import { useActiveConversationTitle } from './use-chat-conversations'

interface ChatTitleProps {
  /** Show a text field instead of the name (the menu's Rename). */
  renaming: boolean
  /** Leave renaming: on Enter, blur, or Escape. */
  onRenamed: () => void
  className?: string | undefined
}

/**
 * The open conversation's name, renamed in place: the menu's Rename turns
 * it into a field of the same size and type, Enter or leaving the field
 * saves, Escape cancels. An empty or unchanged name saves nothing.
 */
export function ChatTitle({ renaming, onRenamed, className }: ChatTitleProps): ReactElement {
  const title = useActiveConversationTitle()
  if (!renaming) {
    return <span className={cn('truncate', className)}>{title}</span>
  }
  return <ChatTitleField initial={title} onDone={onRenamed} className={className} />
}

function ChatTitleField({
  initial,
  onDone,
  className,
}: {
  initial: string
  onDone: () => void
  className: string | undefined
}): ReactElement {
  const { activeConversationId, renameConversation } = useChatSession()
  const [value, setValue] = useState(initial)

  const commit = (): void => {
    const next = value.trim().replaceAll(/\s+/g, ' ')
    if (next !== '' && next !== initial) {
      void renameConversation(activeConversationId, next)
    }
    onDone()
  }

  return (
    <input
      aria-label="Chat name"
      // Rename is an explicit request to type; the field opens focused.
      autoFocus
      value={value}
      maxLength={120}
      enterKeyHint="done"
      onFocus={(event) => event.currentTarget.select()}
      onChange={(event) => setValue(event.currentTarget.value)}
      onBlur={commit}
      onKeyDown={(event) => {
        if (event.key === 'Enter' && !getIsComposing()) {
          event.preventDefault()
          event.currentTarget.blur()
        } else if (event.key === 'Escape') {
          event.preventDefault()
          setValue(initial)
          onDone()
        }
      }}
      className={cn('min-w-0 bg-transparent outline-none', className)}
    />
  )
}

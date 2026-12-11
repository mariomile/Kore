import { useState, type ReactElement } from 'react'
import { chatToMarkdown, createNoteWithTitle } from '@kore/core'
import { Check, ChevronDown, Copy, NotePlus, Pencil, Plus, Trash } from '@/components/icons'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import { toast } from '@/components/ui/toast'
import { formatRecencyLabel } from '@/lib/dates'
import { cn } from '@/lib/utils'
import { useChatSession } from '@/providers/chat-provider'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'
import {
  TOUCH_MENU_CONTENT,
  TOUCH_MENU_ICON,
  TOUCH_MENU_ITEM,
  TOUCH_MENU_LABEL,
} from '@/mobile/touch-menu'
import { useActiveConversationTitle, useChatConversations } from './use-chat-conversations'

/** Recent conversations listed before "Show N more". */
const RECENT_LIMIT = 3

interface ChatConversationMenuProps {
  /** The element that opens the menu (Base UI `render` prop). */
  trigger: ReactElement
  /** Touch sizing: 44pt rows and body-size labels (iPhone). */
  touch?: boolean
  /** Turn the header's title into a text field. */
  onRename: () => void
}

/**
 * The chat's one menu, Craft's arrangement: the last few conversations to
 * jump back into (the rest unfold in place, like the suggestions' "Show N
 * more"), then everything that acts on the open conversation (new, rename,
 * copy, save as note, delete). Groups are separated by space and a
 * quiet label, never a rule. The same menu serves the Mac header and the
 * iPhone sheet; only the row size changes.
 */
export function ChatConversationMenu({
  trigger,
  touch = false,
  onRename,
}: ChatConversationMenuProps): ReactElement {
  const { turns, status, activeConversationId, newChat, openConversation, deleteConversation } =
    useChatSession()
  const { conversations } = useChatConversations()
  const { settings } = useSettings()
  const saveAsNote = useSaveChatAsNote()
  const title = useActiveConversationTitle()
  const settled = turns.length > 0 && status !== 'streaming'
  const [showAll, setShowAll] = useState(false)
  const all = conversations ?? []
  const hidden = all.length - RECENT_LIMIT
  const listed = showAll ? all : all.slice(0, RECENT_LIMIT)

  const item = touch ? TOUCH_MENU_ITEM : 'gap-2 px-2 py-1.5 text-[13px]'
  const label = touch ? TOUCH_MENU_LABEL : 'px-2 pt-1.5 pb-0.5'
  const icon = touch ? TOUCH_MENU_ICON : 'size-4'

  const copyConversation = async (): Promise<void> => {
    try {
      await navigator.clipboard.writeText(chatToMarkdown(turns))
      toast.add({ type: 'success', title: 'Chat copied' })
    } catch {
      toast.add({ type: 'error', title: 'Could not copy the chat' })
    }
  }

  return (
    <DropdownMenu
      onOpenChange={(open) => {
        if (!open) {
          setShowAll(false)
        }
      }}
    >
      <DropdownMenuTrigger render={trigger} />
      <DropdownMenuContent
        aria-label="Chat menu"
        side="bottom"
        align="start"
        sideOffset={8}
        className={cn(touch ? TOUCH_MENU_CONTENT : 'w-64 rounded-xl')}
      >
        <DropdownMenuGroup>
          <DropdownMenuLabel className={label}>Recent chats</DropdownMenuLabel>
          {listed.length === 0 ? (
            <DropdownMenuItem disabled className={cn(item, 'text-text-muted')}>
              No past chats
            </DropdownMenuItem>
          ) : (
            listed.map((conversation) => {
              const current = conversation.id === activeConversationId
              return (
                <DropdownMenuItem
                  key={conversation.id}
                  onClick={() => void openConversation(conversation.id)}
                  className={cn(item, 'items-start')}
                >
                  <span className="flex min-w-0 flex-1 flex-col">
                    <span className="truncate text-text">{conversation.title}</span>
                    <span className={cn('text-text-muted', touch ? 'text-sm' : 'text-xs')}>
                      {formatRecencyLabel(conversation.updatedMs, settings)}
                    </span>
                  </span>
                  {current ? (
                    <Check aria-hidden className={cn(icon, 'mt-0.5 text-accent')} />
                  ) : null}
                </DropdownMenuItem>
              )
            })
          )}
          {hidden > 0 && !showAll ? (
            <DropdownMenuItem
              closeOnClick={false}
              onClick={() => setShowAll(true)}
              className={cn(item, 'text-text-muted')}
            >
              <ChevronDown aria-hidden className={icon} />
              Show {hidden} more
            </DropdownMenuItem>
          ) : null}
        </DropdownMenuGroup>
        {turns.length > 0 ? (
          <DropdownMenuGroup className={touch ? 'mt-2' : 'mt-1.5'}>
            <DropdownMenuLabel className={label}>This chat</DropdownMenuLabel>
            <DropdownMenuItem disabled={!settled} onClick={newChat} className={item}>
              <Plus aria-hidden className={icon} />
              New chat
            </DropdownMenuItem>
            <DropdownMenuItem disabled={!settled} onClick={onRename} className={item}>
              <Pencil aria-hidden className={icon} />
              Rename
            </DropdownMenuItem>
            <DropdownMenuItem
              disabled={!settled}
              onClick={() => void copyConversation()}
              className={item}
            >
              <Copy aria-hidden className={icon} />
              Copy chat
            </DropdownMenuItem>
            <DropdownMenuItem
              disabled={!settled || saveAsNote.saving}
              onClick={() => void saveAsNote.save(title)}
              className={item}
            >
              <NotePlus aria-hidden className={icon} />
              Save as note
            </DropdownMenuItem>
            <DropdownMenuItem
              variant="destructive"
              disabled={!settled}
              onClick={() => void deleteConversation(activeConversationId)}
              className={item}
            >
              <Trash aria-hidden className={icon} />
              Delete
            </DropdownMenuItem>
          </DropdownMenuGroup>
        ) : null}
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

/**
 * Export the transcript as a regular note and open it. The note is a copy:
 * the conversation stays in the chat history untouched.
 */
function useSaveChatAsNote(): { saving: boolean; save: (title: string) => Promise<void> } {
  const { turns } = useChatSession()
  const { graph } = useGraph()
  const { navigate } = useRouter()
  const [saving, setSaving] = useState(false)

  const save = async (title: string): Promise<void> => {
    if (graph === null || saving) {
      return
    }
    setSaving(true)
    try {
      const path = await createNoteWithTitle(
        `Chat — ${title}`,
        graph.generation,
        chatToMarkdown(turns),
      )
      navigate({ kind: 'note', path })
    } catch {
      toast.add({ type: 'error', title: 'Could not save the chat as a note' })
    } finally {
      setSaving(false)
    }
  }

  return { saving, save }
}

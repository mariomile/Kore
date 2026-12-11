import { useState, type ReactElement } from 'react'
import { addDaysIso } from '@kore/utils'
import { useChatConversations } from '@/components/chat/use-chat-conversations'
import { CalendarDays, Chat, Notes } from '@/components/icons'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuLabel,
} from '@/components/ui/dropdown-menu'
import { useNoteRowState } from '@/hooks/use-note-row'
import { formatMobileDayTitle } from '@/lib/dates'
import { noteOpens } from '@/lib/note-opens'
import { useToday } from '@/lib/use-today'
import { cn } from '@/lib/utils'
import {
  TOUCH_MENU_CONTENT,
  TOUCH_MENU_ICON,
  TOUCH_MENU_ITEM,
  TOUCH_MENU_LABEL,
  swallowDismissingTap,
} from '@/mobile/touch-menu'
import { useChatSession } from '@/providers/chat-provider'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'

/** The tab-bar buttons that answer a hold with their recent places. */
export type HeldTab = 'daily' | 'all' | 'chat'

/** A held tab-bar button: which one, and the button the menu rises from. */
export interface TabHold {
  tab: HeldTab
  anchor: HTMLElement
}

/** How many recent places a held tab lists. */
const RECENT_LIMIT = 6

interface TabHoldMenuProps {
  /** The last hold; it stays set while the menu animates out. */
  hold: TabHold
  open: boolean
  onClose: () => void
  /** Open the chat sheet (after a held Chat button picked a conversation). */
  onChat: () => void
}

/**
 * Kore Native's hold on a tab: a tap opens the tab, holding it lists where
 * you were last. Daily offers the last days, Notes the notes this phone
 * opened last, Chat the last conversations. The menu rises from the held
 * button.
 */
export function TabHoldMenu({ hold, open, onClose, onChat }: TabHoldMenuProps): ReactElement {
  return (
    <DropdownMenu
      open={open}
      onOpenChange={(next, details) => {
        if (!next) {
          swallowDismissingTap(details)
          onClose()
        }
      }}
    >
      <DropdownMenuContent
        anchor={hold.anchor}
        side="top"
        // Chat sits at the bar's trailing end: its menu lines up with that edge.
        align={hold.tab === 'chat' ? 'end' : 'start'}
        sideOffset={12}
        aria-label="Recent"
        className={TOUCH_MENU_CONTENT}
      >
        {hold.tab === 'daily' ? <RecentDays /> : null}
        {hold.tab === 'all' ? <RecentNotes /> : null}
        {hold.tab === 'chat' ? <RecentChats onChat={onChat} /> : null}
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

function RecentDays(): ReactElement {
  const today = useToday()
  const { settings } = useSettings()
  const { navigate } = useRouter()
  const days = Array.from({ length: RECENT_LIMIT }, (_, back) => addDaysIso(today, -back))
  return (
    <DropdownMenuGroup>
      <DropdownMenuLabel className={TOUCH_MENU_LABEL}>Recent days</DropdownMenuLabel>
      {days.map((date, back) => (
        <DropdownMenuItem
          key={date}
          onClick={() => navigate(back === 0 ? { kind: 'today' } : { kind: 'daily', date })}
          className={TOUCH_MENU_ITEM}
        >
          <CalendarDays aria-hidden className={cn(TOUCH_MENU_ICON, 'text-text-muted')} />
          <span className="truncate">
            {back === 0
              ? 'Today'
              : back === 1
                ? 'Yesterday'
                : formatMobileDayTitle(date, settings.dateFormat)}
          </span>
        </DropdownMenuItem>
      ))}
    </DropdownMenuGroup>
  )
}

function RecentNotes(): ReactElement {
  const { graph } = useGraph()
  // Read once as the menu opens: the list doesn't move under the finger.
  const [paths] = useState(() =>
    graph === null
      ? []
      : [...noteOpens(graph.root).keys()]
          .filter((path) => path.endsWith('.md'))
          .reverse()
          .slice(0, RECENT_LIMIT),
  )
  return (
    <DropdownMenuGroup>
      <DropdownMenuLabel className={TOUCH_MENU_LABEL}>Recently opened</DropdownMenuLabel>
      {paths.length === 0 ? (
        <DropdownMenuItem disabled className={cn(TOUCH_MENU_ITEM, 'text-text-muted')}>
          No notes opened yet
        </DropdownMenuItem>
      ) : (
        paths.map((path) => <RecentNoteItem key={path} path={path} />)
      )}
    </DropdownMenuGroup>
  )
}

function RecentNoteItem({ path }: { path: string }): ReactElement {
  const { navigate } = useRouter()
  const { row } = useNoteRowState(path)
  const fileName = path.slice(path.lastIndexOf('/') + 1, -'.md'.length)
  return (
    <DropdownMenuItem onClick={() => navigate(routeForPath(path))} className={TOUCH_MENU_ITEM}>
      <Notes aria-hidden className={cn(TOUCH_MENU_ICON, 'text-text-muted')} />
      <span className="truncate">{row?.title || fileName}</span>
    </DropdownMenuItem>
  )
}

function RecentChats({ onChat }: { onChat: () => void }): ReactElement {
  const { conversations } = useChatConversations()
  const { openConversation } = useChatSession()
  const recent = (conversations ?? []).slice(0, RECENT_LIMIT)
  return (
    <DropdownMenuGroup>
      <DropdownMenuLabel className={TOUCH_MENU_LABEL}>Recent chats</DropdownMenuLabel>
      {recent.length === 0 ? (
        <DropdownMenuItem disabled className={cn(TOUCH_MENU_ITEM, 'text-text-muted')}>
          No past chats
        </DropdownMenuItem>
      ) : (
        recent.map((conversation) => (
          <DropdownMenuItem
            key={conversation.id}
            onClick={() => {
              void openConversation(conversation.id)
              onChat()
            }}
            className={TOUCH_MENU_ITEM}
          >
            <Chat aria-hidden className={cn(TOUCH_MENU_ICON, 'text-text-muted')} />
            <span className="truncate">{conversation.title}</span>
          </DropdownMenuItem>
        ))
      )}
    </DropdownMenuGroup>
  )
}

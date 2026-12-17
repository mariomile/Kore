import { useCallback, useMemo, type MouseEvent, type ReactElement, type ReactNode } from 'react'
import {
  closestCenter,
  DndContext,
  PointerSensor,
  useSensor,
  useSensors,
  type DragEndEvent,
} from '@dnd-kit/core'
import {
  arrayMove,
  horizontalListSortingStrategy,
  SortableContext,
  useSortable,
} from '@dnd-kit/sortable'
import { isModEvent } from '@meowdown/core'
import { errorMessage, moveSidebarItem, SIDEBAR_NAV_IDS, type SidebarNavItem } from '@kore/core'
import { Chat, Checklist, Graph, Note, Notebook, Pencil } from '@/components/icons'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { keybindingFor } from '@/lib/commands/app-commands'
import { runCommand } from '@/lib/commands/registry'
import type { CommandContext } from '@/lib/commands/types'
import { openNativeContextMenu } from '@/lib/native-menu/context-menu'
import { startOperation } from '@/lib/operations'
import { sortableTranslateStyle } from '@/lib/sortable-translate'
import { cn } from '@/lib/utils'
import { useOptionalPanes } from '@/providers/panes-provider'
import { useSettings } from '@/providers/settings-provider'
import { isWeeklyNoteRoute, type Route } from '@/routing/route'
import { useMemoryKitActive } from '@/hooks/use-memory-kit'
import { DragHaptics } from '@/components/drag-haptics'

/** What one navigation row needs to render: everything but its position. */
export interface NavRowSpec {
  label: string
  icon: ReactNode
  commandId: string
  /** The page the row opens, for ⌘-click and "Open to the Right" (a split pane). */
  route: Route
  active: boolean
}

export interface NavRowState {
  route: Route
  /** A pinned note is open, so its Pinned row owns the highlight. */
  hasActivePinnedNote: boolean
}

/** The visible label of each row, also its name in the "hidden" menu. */
export const SIDEBAR_NAV_LABELS: Record<SidebarNavItem, string> = {
  daily: 'Daily notes',
  allNotes: 'All notes',
  tasks: 'Tasks',
  chat: 'Chat',
  graph: 'Graph',
  memory: 'Memory',
}

export function navRowSpec(
  id: SidebarNavItem,
  { route, hasActivePinnedNote }: NavRowState,
): NavRowSpec {
  const label = SIDEBAR_NAV_LABELS[id]
  switch (id) {
    case 'daily':
      return {
        label,
        icon: <Pencil className="size-4" />,
        commandId: 'nav.today',
        route: { kind: 'today' },
        active:
          // A week is the daily surface zoomed out: it lights Daily notes.
          (route.kind === 'today' || route.kind === 'daily' || isWeeklyNoteRoute(route)) &&
          !hasActivePinnedNote,
      }
    case 'allNotes':
      // A note lives in All notes, so keep this lit while editing one. A
      // routed tag or folder is that tag's or folder's own page: its row in
      // the Types, Tags or Folders shelf lights instead.
      return {
        label,
        icon: <Note className="size-4" />,
        commandId: 'nav.allNotes',
        route: { kind: 'allNotes', filter: { kind: 'all' } },
        active:
          (route.kind === 'allNotes' &&
            route.filter.kind !== 'tag' &&
            route.filter.kind !== 'folder') ||
          (route.kind === 'note' && !isWeeklyNoteRoute(route) && !hasActivePinnedNote),
      }
    case 'tasks':
      return {
        label,
        icon: <Checklist className="size-4" />,
        commandId: 'nav.tasks',
        route: { kind: 'tasks' },
        active: route.kind === 'tasks',
      }
    case 'chat':
      // Past conversations live in the chat's own Recent chats menu.
      return {
        label,
        icon: <Chat className="size-4" />,
        commandId: 'chat.open',
        route: { kind: 'chat' },
        active: route.kind === 'chat',
      }
    case 'graph':
      return {
        label,
        icon: <Graph className="size-4" />,
        commandId: 'nav.graphMap',
        route: { kind: 'graphMap' },
        active: route.kind === 'graphMap',
      }
    case 'memory':
      return {
        label,
        icon: <Notebook className="size-4" />,
        commandId: 'nav.memory',
        route: { kind: 'memory' },
        active: route.kind === 'memory',
      }
  }
}

function navIdFor(id: unknown): SidebarNavItem | null {
  return SIDEBAR_NAV_IDS.find((entry) => entry === String(id)) ?? null
}

interface SidebarNavProps extends NavRowState {
  context: CommandContext
}

/**
 * The visible primary navigation items in the user's configured order,
 * excluding hidden entries and gating `memory` on an active memory kit.
 */
export function useVisibleSidebarNav(): SidebarNavItem[] {
  const { settings } = useSettings()
  const hidden = settings.hiddenSidebarItems
  const memoryKit = useMemoryKitActive()
  return useMemo(
    () =>
      settings.sidebarNav.filter((id) => !hidden.includes(id) && (id !== 'memory' || memoryKit)),
    [settings.sidebarNav, hidden, memoryKit],
  )
}

/**
 * The Home surface's primary navigation: one row of round icon buttons (a
 * tooltip names each and teaches its shortcut), in the user's arrangement.
 * Buttons drag into any order (the same 4px activation as the shelves, so a
 * click still navigates), and a right-click offers Move left, Move right and
 * Hide. Hidden buttons come back from the "hidden" menu at the foot of the
 * shelves. Order and hidden set persist in the `sidebarNav` /
 * `hiddenSidebarItems` settings.
 */
export function SidebarNav({ context, route, hasActivePinnedNote }: SidebarNavProps): ReactElement {
  const { updateSettingsWith } = useSettings()
  const sensors = useSensors(useSensor(PointerSensor, { activationConstraint: { distance: 4 } }))
  const visible = useVisibleSidebarNav()
  // A row opens beside the focused page too, the way ⌘-click on a note does
  // (Mario, 2026-12-11: the Chat in split). The note window has no panes.
  const panes = useOptionalPanes()
  const openToSide = useMemo(
    () =>
      panes === null
        ? null
        : (route: Route): void => {
            panes.openInPane(route, { from: panes.activePane.id })
          },
    [panes],
  )

  const handleDragEnd = useCallback(
    (event: DragEndEvent): void => {
      const { active, over } = event
      const dragged = navIdFor(active.id)
      const target = over === null ? null : navIdFor(over.id)
      if (dragged === null || target === null || dragged === target) {
        return
      }
      updateSettingsWith((current) => {
        const from = current.sidebarNav.indexOf(dragged)
        const to = current.sidebarNav.indexOf(target)
        return from === -1 || to === -1
          ? {}
          : { sidebarNav: arrayMove(current.sidebarNav, from, to) }
      })
    },
    [updateSettingsWith],
  )

  const openMenu = useCallback(
    (id: SidebarNavItem, index: number, route: Route): void => {
      const move = (direction: 'up' | 'down') => () => {
        updateSettingsWith((current) => ({
          sidebarNav: moveSidebarItem(
            current.sidebarNav,
            current.sidebarNav.filter((entry) => !current.hiddenSidebarItems.includes(entry)),
            id,
            direction,
          ),
        }))
      }
      const items = [
        ...(openToSide === null
          ? []
          : [{ text: 'Open to the Right', action: () => openToSide(route) }]),
        ...(index > 0 ? [{ text: 'Move Left', action: move('up') }] : []),
        ...(index < visible.length - 1 ? [{ text: 'Move Right', action: move('down') }] : []),
        {
          text: `Hide ${SIDEBAR_NAV_LABELS[id]}`,
          action: () => {
            updateSettingsWith((current) => ({
              hiddenSidebarItems: [
                ...current.hiddenSidebarItems.filter((entry) => entry !== id),
                id,
              ],
            }))
          },
        },
      ]
      void openNativeContextMenu({ items }).catch((cause: unknown) => {
        startOperation('Opening sidebar menu').fail(errorMessage(cause))
      })
    },
    [openToSide, updateSettingsWith, visible.length],
  )

  return (
    <nav aria-label="Primary" className="mt-3 flex flex-none items-center gap-1 px-2.5">
      <DndContext sensors={sensors} collisionDetection={closestCenter} onDragEnd={handleDragEnd}>
        <DragHaptics />
        <SortableContext items={visible} strategy={horizontalListSortingStrategy}>
          {visible.map((id, index) => {
            const spec = navRowSpec(id, { route, hasActivePinnedNote })
            return (
              <SortableNavRow
                key={id}
                id={id}
                spec={spec}
                onRun={(event) => {
                  if (openToSide !== null && isModEvent(event)) {
                    openToSide(spec.route)
                  } else {
                    void runCommand(spec.commandId, context)
                  }
                }}
                onContextMenu={(event) => {
                  event.preventDefault()
                  openMenu(id, index, spec.route)
                }}
              />
            )
          })}
        </SortableContext>
      </DndContext>
    </nav>
  )
}

interface SortableNavRowProps {
  id: SidebarNavItem
  spec: NavRowSpec
  onRun: (event: MouseEvent<HTMLElement>) => void
  onContextMenu: (event: MouseEvent<HTMLElement>) => void
}

function SortableNavRow({ id, spec, onRun, onContextMenu }: SortableNavRowProps): ReactElement {
  const { isDragging, listeners, setNodeRef, transform, transition } = useSortable({ id })
  const binding = keybindingFor(spec.commandId) ?? undefined
  return (
    <div
      ref={setNodeRef}
      data-sidebar-nav={id}
      style={sortableTranslateStyle(transform, transition)}
      className={cn('touch-none', isDragging && 'relative z-10 opacity-70')}
      onContextMenu={onContextMenu}
      {...listeners}
    >
      <Tooltip>
        <TooltipTrigger
          delay={500}
          render={
            <button
              type="button"
              aria-label={spec.label}
              aria-current={spec.active ? 'page' : undefined}
              onClick={onRun}
              className={cn(
                'flex size-8 items-center justify-center rounded-full outline-none select-none',
                'transition-[background-color,color,scale] duration-150 ease-swift active:scale-[0.96]',
                'focus-visible:ring-2 focus-visible:ring-accent/40',
                spec.active
                  ? 'bg-surface-active text-accent'
                  : 'text-text-secondary hover:bg-surface-hover hover:text-text',
              )}
            >
              {spec.icon}
            </button>
          }
        />
        <TooltipContent side="bottom">
          {spec.label} {binding === undefined ? null : <ShortcutKeys binding={binding} />}
        </TooltipContent>
      </Tooltip>
    </div>
  )
}

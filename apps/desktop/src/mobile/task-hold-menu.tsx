import type { ReactElement } from 'react'
import { taskContentPriority, type OpenTask, type TaskPriority } from '@kore/core'
import { Check, ExternalLink, Flag, Pencil } from '@/components/icons'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuLabel,
} from '@/components/ui/dropdown-menu'
import { taskContent } from '@/lib/tasks/task-content'
import { cn } from '@/lib/utils'
import {
  TOUCH_MENU_CONTENT,
  TOUCH_MENU_ICON,
  TOUCH_MENU_ITEM,
  TOUCH_MENU_LABEL,
  swallowDismissingTap,
} from '@/mobile/touch-menu'

const PRIORITIES: readonly { value: TaskPriority | null; label: string }[] = [
  { value: 'high', label: 'High' },
  { value: 'medium', label: 'Medium' },
  { value: null, label: 'None' },
]

interface TaskHoldMenuProps {
  task: OpenTask
  /** The held row text the menu opens under. */
  anchor: HTMLElement
  open: boolean
  onOpenChange: (open: boolean) => void
  onEdit: () => void
  onSetPriority: (priority: TaskPriority | null) => void
  onOpenNote: () => void
}

/**
 * Kore Native's hold on a task: Edit, the priority marks (`!!` high, `!`
 * medium) without opening the sheet, and the note the task lives in.
 */
export function TaskHoldMenu({
  task,
  anchor,
  open,
  onOpenChange,
  onEdit,
  onSetPriority,
  onOpenNote,
}: TaskHoldMenuProps): ReactElement {
  const current = taskContentPriority(taskContent(task.raw))
  return (
    <DropdownMenu
      open={open}
      onOpenChange={(next, details) => {
        if (!next) {
          swallowDismissingTap(details)
        }
        onOpenChange(next)
      }}
    >
      <DropdownMenuContent
        anchor={anchor}
        side="bottom"
        align="start"
        sideOffset={4}
        aria-label="Task actions"
        className={TOUCH_MENU_CONTENT}
      >
        <DropdownMenuItem onClick={onEdit} className={TOUCH_MENU_ITEM}>
          <Pencil aria-hidden className={TOUCH_MENU_ICON} />
          Edit
        </DropdownMenuItem>
        <DropdownMenuGroup className="mt-1">
          <DropdownMenuLabel className={TOUCH_MENU_LABEL}>Priority</DropdownMenuLabel>
          {PRIORITIES.map(({ value, label }) => (
            <DropdownMenuItem
              key={label}
              onClick={() => {
                if (value !== current) {
                  onSetPriority(value)
                }
              }}
              className={TOUCH_MENU_ITEM}
            >
              <Flag
                aria-hidden
                className={cn(
                  TOUCH_MENU_ICON,
                  // Mono-accent, as the row's own mark: only high speaks in colour.
                  value === 'high'
                    ? 'text-destructive'
                    : value === 'medium'
                      ? 'text-text-secondary'
                      : 'text-text-muted',
                )}
              />
              <span className="flex-1">{label}</span>
              {value === current ? (
                <Check aria-hidden className={cn(TOUCH_MENU_ICON, 'text-accent')} />
              ) : null}
            </DropdownMenuItem>
          ))}
        </DropdownMenuGroup>
        <DropdownMenuItem onClick={onOpenNote} className={cn(TOUCH_MENU_ITEM, 'mt-1')}>
          <ExternalLink aria-hidden className={TOUCH_MENU_ICON} />
          <span className="truncate">
            {task.dailyDate !== null ? 'Open the day' : `Open ${task.noteTitle || 'note'}`}
          </span>
        </DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

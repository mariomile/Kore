import { useState, type ReactElement } from 'react'
import { CheckCircle, Circle } from '@/components/icons'
import type { OpenTask, TaskPriority } from '@kore/core'
import { getIsComposing } from '@meowdown/core'
import { TaskText } from '@/components/tasks/task-text'
import { formatShortDate } from '@/lib/dates'
import { taskKey } from '@/lib/tasks/task-identity'
import { useTaskCheckboxToggle } from '@/lib/tasks/use-task-checkbox-toggle'
import { cn } from '@/lib/utils'
import { haptic } from '@/lib/haptics'
import { TaskHoldMenu } from '@/mobile/task-hold-menu'
import { useLongPress } from '@/mobile/use-long-press'
import { useSettings } from '@/providers/settings-provider'

interface MobileTaskRowProps {
  task: OpenTask
  /** Show the source-note date — date buckets aggregate tasks from many notes. */
  showSource: boolean
  /** Open the quick-edit sheet for this task (V1 mobile: tap edits in place). */
  onEdit: (task: OpenTask) => void
  /** Set the task's priority mark from its hold menu. */
  onSetPriority: (task: OpenTask, priority: TaskPriority | null) => void
  /** Open the note the task lives in, from its hold menu. */
  onOpenNote: (path: string) => void
}

/**
 * One task row on the mobile Tasks tab (V1 mobile design over Plan 18 data): a
 * round checkbox that toggles the task through the same guarded write-back as
 * desktop — with a light haptic, V1's check feedback — and the task content
 * rendered as markdown. A completed (struck) row stays visible until archived.
 * Tapping the row body gives the same light confirmation and opens the
 * quick-edit sheet instead of desktop's multi-select; there is no inline editor
 * on touch. Holding the row opens Kore Native's task menu (Edit, Priority,
 * Open note).
 */
export function MobileTaskRow({
  task,
  showSource,
  onEdit,
  onSetPriority,
  onOpenNote,
}: MobileTaskRowProps): ReactElement {
  const { settings } = useSettings()
  const { toggle, isPending } = useTaskCheckboxToggle(task)
  const label = task.text || 'Empty task'
  const edit = (): void => onEdit(task)
  // Holding the row opens its menu under the row's text; it stays mounted
  // after the first hold so it can animate out.
  const [heldRow, setHeldRow] = useState<HTMLElement | null>(null)
  const [menuOpen, setMenuOpen] = useState(false)
  const hold = useLongPress<HTMLDivElement>((body) => {
    setHeldRow(body)
    setMenuOpen(true)
  })

  return (
    <li data-task-key={taskKey(task)} className="flex min-h-12 items-start bg-surface">
      <button
        type="button"
        aria-label={task.checked ? `Reopen: ${label}` : `Complete: ${label}`}
        disabled={isPending}
        onClick={() => {
          haptic('toggle')
          toggle()
        }}
        // A generous touch target around the small glyph; self-stretch keeps
        // the circle vertically centered in the row as task text wraps.
        className="flex shrink-0 self-stretch items-center pl-4 pr-3 text-text-muted disabled:opacity-50"
      >
        {task.checked ? (
          <CheckCircle aria-hidden className="size-5 text-accent" />
        ) : (
          <Circle aria-hidden className="size-5" />
        )}
      </button>
      {/* A div with the button role, not a real <button>: the markdown inside
          can contain links, and interactive content can't nest in a button
          (desktop's row body makes the same trade). TaskText itself is
          pointer-events-none, so taps land here. */}
      <div
        role="button"
        tabIndex={0}
        aria-label={`Edit: ${label}`}
        {...hold.handlers}
        onClick={() => {
          if (!hold.consumeClick()) {
            edit()
          }
        }}
        onKeyDown={(event) => {
          if (getIsComposing()) {
            return
          }
          if (event.key === 'Enter' || event.key === ' ') {
            event.preventDefault()
            edit()
          }
        }}
        className="flex min-w-0 flex-1 cursor-pointer items-start gap-3 py-3 pr-4 text-left focus-visible:outline-none"
      >
        <span
          className={cn(
            'min-w-0 flex-1 break-words text-sm leading-6 text-text',
            task.checked && 'text-text-muted line-through',
          )}
        >
          <TaskText task={task} />
        </span>
        {showSource && task.dailyDate !== null ? (
          // The compact date, not desktop's long day label — a phone row can't
          // spare "Mon, June 1st, 2026" (V1 mobile's small gray source label).
          <span className="mt-0.5 shrink-0 whitespace-nowrap text-xs text-text-muted">
            {formatShortDate(task.dailyDate, settings.dateFormat)}
          </span>
        ) : null}
      </div>
      {heldRow !== null ? (
        <TaskHoldMenu
          task={task}
          anchor={heldRow}
          open={menuOpen}
          onOpenChange={setMenuOpen}
          onEdit={edit}
          onSetPriority={(priority) => onSetPriority(task, priority)}
          onOpenNote={() => onOpenNote(task.notePath)}
        />
      ) : null}
    </li>
  )
}

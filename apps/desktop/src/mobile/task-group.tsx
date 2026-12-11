import { Fragment, type ReactElement } from 'react'
import { Plus } from '@/components/icons'
import { groupTaskContexts, type OpenTask, type TaskGroup, type TaskPriority } from '@kore/core'
import { TaskBreadcrumbs } from '@/components/tasks/task-breadcrumbs'
import { Button } from '@/components/ui/button'
import { formatDayLabel } from '@/lib/dates'
import {
  addTargetForGroup,
  taskGroupHeaderStyle,
  taskGroupLabel,
} from '@/lib/tasks/task-group-presentation'
import { taskKey } from '@/lib/tasks/task-identity'
import type { InsertTaskTarget } from '@/lib/tasks/task-insert-target'
import { cn } from '@/lib/utils'
import { MobileTaskRow } from '@/mobile/task-row'
import { useSettings } from '@/providers/settings-provider'

interface MobileTaskGroupProps {
  group: TaskGroup
  /** Today's ISO date — the Current group's "+" adds to today's daily. */
  today: string
  /** Add a task to this group and open its quick-edit sheet. */
  onAdd: (target: InsertTaskTarget) => void
  /** Open the quick-edit sheet for a tapped row. */
  onEdit: (task: OpenTask) => void
  /** Open a note group's source note from its header, or a task's from its hold menu. */
  onOpen: (notePath: string) => void
  /** Set a task's priority mark from its hold menu. */
  onSetPriority: (task: OpenTask, priority: TaskPriority | null) => void
}

/**
 * One section of the mobile Tasks tab: a sticky, colour-coded header — a date
 * bucket (Current/Overdue/Upcoming) or a note — with a task count (V1 mobile
 * showed counts on its groups) over the rows. A note group's header opens the
 * note; Current and note groups grow a "+" that adds a task there and opens
 * its quick-edit sheet. Consecutive tasks sharing an outline context render
 * under the same read-only breadcrumb row, matching desktop's grouping.
 */
export function MobileTaskGroup({
  group,
  today,
  onAdd,
  onEdit,
  onOpen,
  onSetPriority,
}: MobileTaskGroupProps): ReactElement {
  const showSource = group.kind !== 'note'
  const { notePath } = group
  const { icon, iconClass, labelClass } = taskGroupHeaderStyle(group)
  const { settings } = useSettings()
  const label = taskGroupLabel(group, (iso) => formatDayLabel(iso, settings.dateFormat))
  const addTarget = addTargetForGroup(group, today)
  const contexts = groupTaskContexts(group.tasks)

  return (
    <section>
      {/* Sticky offsets resolve against the scroller's content box, so the
          scroller's own glass-header padding-top already pins this below the
          floating header — top-0 is the correct offset, not the header
          height (which would double it). */}
      <div className="sticky top-0 z-10 flex items-center gap-2 bg-surface-sunken px-4 py-1.5">
        <h2 className={cn('flex min-w-0 items-center gap-2 text-sm font-medium', labelClass)}>
          <span className={iconClass}>{icon}</span>
          {/* The pin icon alone is invisible to screen readers (aria-hidden). */}
          {group.kind === 'note' && group.tasks[0]?.isPinned ? (
            <span className="sr-only">Pinned:</span>
          ) : null}
          {group.kind === 'note' && notePath !== null ? (
            <button
              type="button"
              onClick={() => {
                onOpen(notePath)
              }}
              className="truncate"
            >
              {label}
            </button>
          ) : (
            <span className="truncate">{label}</span>
          )}
          <span className="text-xs font-normal text-text-muted">{group.tasks.length}</span>
        </h2>
        {addTarget !== null ? (
          <button
            type="button"
            aria-label={`Add a task to ${group.kind === 'current' || group.kind === 'today' ? 'today' : label}`}
            onClick={() => onAdd(addTarget)}
            className="-my-2.5 ml-auto flex size-11 flex-none items-center justify-center rounded-full text-text-muted active:bg-surface-hover"
          >
            <Plus aria-hidden className="size-4" />
          </button>
        ) : null}
      </div>
      {group.tasks.length === 0 ? (
        // A Todoist-style view's empty bucket (Today with nothing due) keeps
        // its header; this line says so and offers the header's own "+".
        <div className="flex items-center gap-3 px-4 py-3">
          <p className="min-w-0 flex-1 text-sm text-text-muted">{emptyGroupMessage(group)}</p>
          {addTarget !== null ? (
            <Button variant="outline" onClick={() => onAdd(addTarget)}>
              Add a task
            </Button>
          ) : null}
        </div>
      ) : null}
      <ul className="flex flex-col">
        {contexts.map((context) => (
          <Fragment key={taskKey(context.tasks[0]!)}>
            {/* The shared breadcrumb renders a div, since the desktop screen
              flattens its rows into a virtualized sequence that is not a list.
              This tab keeps a real list, so it supplies the item wrapper. */}
            <li>
              <TaskBreadcrumbs
                breadcrumbs={context.visibleBreadcrumbs}
                className="px-4 pb-1 pt-3"
              />
            </li>
            {context.tasks.map((task) => (
              <MobileTaskRow
                key={taskKey(task)}
                task={task}
                showSource={showSource}
                onEdit={onEdit}
                onSetPriority={onSetPriority}
                onOpenNote={onOpen}
              />
            ))}
          </Fragment>
        ))}
      </ul>
    </section>
  )
}

/** The empty-bucket line: Today and Inbox read as a clear day, not an error. */
function emptyGroupMessage(group: TaskGroup): string {
  switch (group.kind) {
    case 'today':
    case 'current':
      return 'Nothing due today.'
    case 'inbox':
      return 'Your inbox is clear.'
    default:
      return 'No tasks'
  }
}

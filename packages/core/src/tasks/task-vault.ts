import { newBlockId } from '../markdown/block-ids'
import {
  isAssigneeName,
  isOpenTask,
  patchSharedTask,
  readSharedTasks,
  type SharedTask,
  type TaskPatch,
} from './shared-task'

/** Finding and changing shared tasks in a host's notes, under the task tools. */

/** The word that names the vault's owner as an assignee. */
export const USER = 'user'

/** A note as the tools read it. */
export interface TaskNote {
  readonly path: string
  readonly title: string
  /** `YYYY-MM-DD` for a daily note, else null. */
  readonly daily: string | null
  readonly source: string
}

/** What one edit did: the note's new text and the lines it changed, for the change log. */
export interface TaskEdit {
  readonly source: string
  readonly before: string
  readonly after: string
}

/** Where the tools find and write tasks. */
export interface TaskVault {
  /** Every note that may hold an open task. */
  openTaskNotes(): Promise<readonly TaskNote[]>
  /** Notes that may hold the block id `id`, open or not. */
  notesWithId(id: string): Promise<readonly TaskNote[]>
  /** The note a date, path or title names; throws the host's refusal when none does. */
  findNote(reference: string): Promise<TaskNote>
  /** The note for tasks that belong to no other, created when missing. */
  tasksNote(): Promise<TaskNote>
  /**
   * Apply `edit` to the note's current text and write it only if nobody wrote
   * in between, else run `edit` again on the newer text: what makes a claim safe.
   */
  edit(path: string, edit: (source: string) => TaskEdit): Promise<void>
}

/** Who is calling, and when. */
export interface TaskCaller {
  /** The connection's name; null for the vault's owner key. */
  readonly agent: string | null
  readonly now: Date
}

/** A refusal the agent should read, not a crash. */
export class TaskToolError extends Error {}

/** A name as an `@assignee`: "Claude Code" is `claude-code`. */
export function assigneeSlug(name: string): string {
  const slug = name
    .trim()
    .toLowerCase()
    .replace(/^@/, '')
    .replaceAll(/[^\p{L}\p{N}_-]+/gu, '-')
    .replaceAll(/^\P{L}+|-+$/gu, '')
  if (!isAssigneeName(slug)) {
    throw new TaskToolError(`"${name}" can’t name an agent: use letters, digits, - or _.`)
  }
  return slug
}

export function holds(task: SharedTask, slug: string | null): boolean {
  return (task.assignee?.toLowerCase() ?? null) === slug
}

export interface FoundTask {
  readonly note: TaskNote
  readonly task: SharedTask
}

export function tasksIn(notes: readonly TaskNote[]): FoundTask[] {
  return notes.flatMap((note) => readSharedTasks(note.source).map((task) => ({ note, task })))
}

/** A task as the agent reads it; the user's own has `assignee: "user"`. */
export function describeTask({ note, task }: FoundTask) {
  return {
    ...(task.id === null ? {} : { id: task.id }),
    text: task.text,
    state: task.state,
    assignee: task.assignee ?? USER,
    ...(task.dueDate === null ? {} : { due: task.dueDate }),
    ...(task.dueTime === null ? {} : { time: task.dueTime }),
    ...(task.priority === null ? {} : { priority: task.priority }),
    ...(task.needsApproval ? { approve: true } : {}),
    note: note.path,
  }
}

export async function findTask(vault: TaskVault, reference: string): Promise<FoundTask> {
  const wanted = reference.trim()
  const id = wanted.replace(/^\^/, '')
  const open = tasksIn(await vault.openTaskNotes()).filter(({ task }) => isOpenTask(task))
  let found = open.filter(({ task }) => task.id === id)
  if (found.length === 0 && /^[a-z0-9-]+$/i.test(id)) {
    found = tasksIn(await vault.notesWithId(id)).filter(({ task }) => task.id === id)
  }
  if (found.length === 0) {
    const words = wanted.toLowerCase()
    found = open.filter(({ task }) => task.text.toLowerCase() === words)
  }
  const [only, ...others] = found
  if (only === undefined) {
    throw new TaskToolError(`No task matches "${wanted}". Look it up with list_tasks.`)
  }
  if (others.length > 0) {
    const places = found
      .slice(0, 5)
      .map(
        ({ note, task }) =>
          `${task.id === null ? '' : `${task.id} `}"${task.text}" in ${note.path}`,
      )
    throw new TaskToolError(`Several tasks match "${wanted}": ${places.join('; ')}.`)
  }
  return only
}

/**
 * Change one task. `patch` sees the task as it stands in the note's current
 * text and throws to refuse, so two agents can never both pass its check.
 */
export async function changeTask(
  vault: TaskVault,
  reference: string,
  caller: TaskCaller,
  patch: (task: SharedTask) => TaskPatch,
) {
  const { note, task: seen } = await findTask(vault, reference)
  const id = seen.id ?? newBlockId()
  let changed = seen
  await vault.edit(note.path, (source) => {
    const task = readSharedTasks(source).find((candidate) =>
      seen.id === null ? candidate.raw === seen.raw : candidate.id === seen.id,
    )
    if (task === undefined) {
      throw new TaskToolError(`"${seen.text}" just changed in ${note.path}. Look it up again.`)
    }
    const today = caller.now.toISOString().slice(0, 10)
    const next = patchSharedTask(source, task, patch(task), id, today)
    changed = readSharedTasks(next).find((candidate) => candidate.id === id) ?? task
    const lines = (text: string, { line, end }: SharedTask) =>
      text.split('\n').slice(line, end).join('\n')
    return { source: next, before: lines(source, task), after: lines(next, changed) }
  })
  return describeTask({ note, task: changed })
}

const RANK = { high: 0, medium: 1, none: 2 } as const

export function byUrgency({ task: left }: FoundTask, { task: right }: FoundTask): number {
  const due = (left.dueDate ?? '9999').localeCompare(right.dueDate ?? '9999')
  return due !== 0 ? due : RANK[left.priority ?? 'none'] - RANK[right.priority ?? 'none']
}

/** The open tasks `agent` has, most urgent first, as the task tools list them. */
export function openTasksOf(notes: readonly TaskNote[], agent: string) {
  const slug = assigneeSlug(agent)
  return tasksIn(notes)
    .filter(({ task }) => isOpenTask(task) && holds(task, slug))
    .sort(byUrgency)
    .map(describeTask)
}

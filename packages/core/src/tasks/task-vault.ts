import { isTemplatePath } from '../graph/paths'
import { compareTaskPriority, type TaskPriority } from '../indexing/task-priority'
import {
  isAssigneeName,
  isOpenTask,
  readSharedTasks,
  type SharedTask,
  type TaskState,
} from './shared-task'
import { patchSharedTask, type TaskPatch } from './shared-task-edit'

/** Finding and changing shared tasks in a host's notes, under the task tools. */

/** The word that names the vault's owner as an assignee. */
export const USER = 'user'
/** The word that names the calling agent as an assignee. */
export const ME = 'me'

/** The title of the note for tasks that belong to no project. */
export const TASKS_NOTE = 'Tasks'

/** A note as the tools read it. */
export interface TaskNote {
  readonly path: string
  readonly title: string
  /** `YYYY-MM-DD` for a daily note, else null. */
  readonly daily: string | null
  readonly source: string
}

/** What one edit did: the note's new text and the lines it changed, for the change log. */
export interface TaskEdit<Result> {
  readonly source: string
  readonly before: string
  readonly after: string
  /** What {@link TaskVault.edit}, and with it the tool, answers once this is written. */
  readonly result: Result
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
  edit<Result extends object>(
    path: string,
    edit: (source: string) => TaskEdit<Result>,
  ): Promise<Result>
}

/** Who is calling, when, and with what new id. */
export interface TaskCaller {
  /** The connection's name; null for the vault's owner key. */
  readonly agent: string | null
  readonly now: Date
  /** A fresh block id, for the task of this call that has none. */
  readonly newId: string
}

/** A refusal the agent should read, not a crash. */
export class TaskToolError extends Error {
  constructor(
    message: string,
    /** `notFound` when no one task or note answers the name given. */
    readonly kind: 'refused' | 'notFound' = 'refused',
  ) {
    super(message)
  }
}

/** A name as an `@assignee` ("Claude Code" is `claude-code`), or null when it can't be one. */
function slugOf(name: string): string | null {
  const slug = name
    .trim()
    .toLowerCase()
    .replace(/^@/, '')
    .replaceAll(/[^\p{L}\p{N}_-]+/gu, '-')
    .replaceAll(/^\P{L}+|-+$/gu, '')
  return isAssigneeName(slug) && slug !== USER && slug !== ME ? slug : null
}

/** An agent's name as an `@assignee`; refused when it can't be one. */
export function assigneeSlug(name: string): string {
  const slug = slugOf(name)
  if (slug === null) {
    throw new TaskToolError(`"${name}" can’t name an agent: pass a name such as "Ada".`)
  }
  return slug
}

/** Whether `slug` has the task; null asks for the user. */
export function holds(task: SharedTask, slug: string | null): boolean {
  return (task.assignee?.toLowerCase() ?? null) === slug
}

/** A task and the note it is in. */
export interface FoundTask {
  readonly note: TaskNote
  readonly task: SharedTask
}

/** Every task of `notes`, open or not; a template's checkboxes are not tasks. */
export function tasksIn(notes: readonly TaskNote[]): FoundTask[] {
  return notes
    .filter(({ path }) => !isTemplatePath(path))
    .flatMap((note) => readSharedTasks(note.source).map((task) => ({ note, task })))
}

/** A task as the agent reads it; the user's own has `assignee: "user"`. */
export interface TaskView {
  readonly id?: string
  readonly text: string
  readonly state: TaskState
  readonly assignee: string
  readonly due?: string
  readonly time?: string
  readonly priority?: TaskPriority
  readonly approve?: true
  readonly note: string
}

/** The {@link TaskView} of a task; what is not set is left out. */
export function describeTask({ note, task }: FoundTask): TaskView {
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

/**
 * The task `reference` names: an open one with that id, else a closed one,
 * else an open one with exactly those words. Refused when several match.
 */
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
    throw new TaskToolError(`No task matches "${wanted}". Look it up with list_tasks.`, 'notFound')
  }
  if (others.length > 0) {
    const places = found
      .slice(0, 5)
      .map(
        ({ note, task }) =>
          `${task.id === null ? '' : `${task.id} `}"${task.text}" in ${note.path}`,
      )
    throw new TaskToolError(`Several tasks match "${wanted}": ${places.join('; ')}.`, 'notFound')
  }
  return only
}

/** `seen` in a newer reading of its note: the same line, else the one task that carries its id. */
function sameTask(tasks: readonly SharedTask[], seen: SharedTask): SharedTask | undefined {
  const same = tasks.find(({ raw }) => raw === seen.raw)
  if (same !== undefined || seen.id === null) {
    return same
  }
  const [only, ...others] = tasks.filter(({ id }) => id === seen.id)
  return others.length === 0 ? only : undefined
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
  /** What the answer tells beside the task, given the task as it was. */
  extra: (before: SharedTask) => object = () => ({}),
): Promise<TaskView> {
  const { note, task: seen } = await findTask(vault, reference)
  const id = seen.id ?? caller.newId
  return await vault.edit(note.path, (source) => {
    const task = sameTask(readSharedTasks(source), seen)
    if (task === undefined) {
      throw new TaskToolError(`"${seen.text}" just changed in ${note.path}. Look it up again.`)
    }
    const today = caller.now.toISOString().slice(0, 10)
    const next = patchSharedTask(source, task, patch(task), id, today)
    const changed = readSharedTasks(next).find(({ line }) => line === task.line) ?? task
    const lines = (text: string, { line, end }: SharedTask) =>
      text.split('\n').slice(line, end).join('\n')
    return {
      source: next,
      before: lines(source, task),
      after: lines(next, changed),
      result: { ...describeTask({ note, task: changed }), ...extra(task) },
    }
  })
}

/** Sorts by due date, then priority; tasks without either go last. */
export function byUrgency({ task: left }: FoundTask, { task: right }: FoundTask): number {
  const due = (left.dueDate ?? '9999').localeCompare(right.dueDate ?? '9999')
  return due !== 0 ? due : compareTaskPriority(left.priority, right.priority)
}

/** The open tasks `agent` has, most urgent first, as the task tools list them. */
export function openTasksOf(notes: readonly TaskNote[], agent: string): TaskView[] {
  const slug = slugOf(agent)
  if (slug === null) {
    return []
  }
  return tasksIn(notes)
    .filter(({ task }) => isOpenTask(task) && holds(task, slug))
    .sort(byUrgency)
    .map(describeTask)
}

/**
 * Refuse a free edit that would close, or lose from the list, a task only the
 * user may close: agents finish those with complete_task, the user approves in Kore.
 */
export function refuseApproval(before: string, after: string): void {
  const waiting = (source: string) =>
    readSharedTasks(source).filter((task) => task.needsApproval && isOpenTask(task))
  const left = waiting(after)
  // Each one needs its own line afterwards: a twin or a decoy can't stand for two.
  for (const task of waiting(before)) {
    const kept = left.findIndex(({ id, text }) => id === task.id && text === task.text)
    if (kept === -1) {
      throw new TaskToolError(
        `Only the user can close "${task.text}" (#approve). Use complete_task to send it for their ok, or update_task to change it.`,
      )
    }
    left.splice(kept, 1)
  }
}

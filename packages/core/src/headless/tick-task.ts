import { ToolRefusal } from '../agent-tools/tool-refusal'
import { isTemplatePath } from '../graph/paths'
import { taskContentRepeat } from '../indexing/task-repeat'
import { foldKey } from '../markdown/keys'
import { isOpenTask, readSharedTasks, readTaskLine, type SharedTask } from '../tasks/shared-task'
import { setTaskState, withoutNextOccurrence } from '../tasks/shared-task-edit'
import { refuseApproval, type TaskNote, type TaskVault } from '../tasks/task-vault'

/** `kore done`: which task, by its words, and who asks. */
export interface TickRequest {
  /** The task's words, or a part of them that only it has. */
  readonly text: string
  /** The one note to look in, or null for the whole vault. */
  readonly note: string | null
  /** Reopen a done task instead. */
  readonly undo: boolean
  /** An agent asks, not the vault's owner. */
  readonly byAgent: boolean
  /** The user's date, which a repeating task counts from. */
  readonly today: string
}

/** What `kore done --json` answers. */
export interface TickedTask {
  readonly path: string
  readonly text: string
  readonly checked: boolean
  /** Reopening a repeating task: whether the next one it had left is gone too. */
  readonly nextOccurrence?: 'removed' | 'left'
}

interface Candidate {
  readonly path: string
  readonly task: SharedTask
  /** The line's words with their stamps, as the user reads them. */
  readonly content: string
}

/** Tick the one task of `notes` that `request` names, or reopen it. */
export async function tickTask(
  vault: TaskVault,
  notes: readonly TaskNote[],
  request: TickRequest,
): Promise<TickedTask> {
  const { path, task: seen, content } = theOneNamed(candidatesIn(notes, request), request)
  return await vault.edit(path, (source) => {
    const same = readSharedTasks(source).filter(({ raw }) => raw === seen.raw)
    const [task] = same
    if (task === undefined || same.length > 1) {
      throw new ToolRefusal(`"${content}" just changed in ${path}. Try again.`)
    }
    const takenBack = request.undo ? withoutNextOccurrence(source, task, request.today) : null
    const from = takenBack ?? source
    const next = setTaskState(from, task, request.undo ? 'todo' : 'done', request.today)
    if (request.byAgent) {
      refuseApproval(from, next)
    }
    const after = next.split('\n')[task.line] ?? ''
    const result: TickedTask = {
      path,
      text: content,
      checked: !request.undo,
      ...(request.undo && taskContentRepeat(content) !== null
        ? { nextOccurrence: takenBack === null ? 'left' : 'removed' }
        : {}),
    }
    return { source: next, before: task.raw, after, result }
  })
}

function candidatesIn(notes: readonly TaskNote[], { note, undo }: TickRequest): Candidate[] {
  return notes
    .filter(({ path }) => note !== null || !isTemplatePath(path))
    .flatMap(({ path, source }) =>
      readSharedTasks(source)
        .filter((task) => (undo ? task.state === 'done' : isOpenTask(task)))
        .map((task) => ({ path, task, content: readTaskLine(task.raw)?.content ?? task.text })),
    )
}

/** The task with exactly the words asked for, else the only one that holds them. */
function theOneNamed(candidates: readonly Candidate[], { text, undo }: TickRequest): Candidate {
  const wanted = foldKey(text)
  const exact = candidates.filter(
    ({ task, content }) => foldKey(content) === wanted || foldKey(task.text) === wanted,
  )
  const matches =
    exact.length > 0 ? exact : candidates.filter(({ content }) => foldKey(content).includes(wanted))
  const [only, ...others] = matches
  const state = undo ? 'done' : 'open'
  if (only === undefined) {
    throw new ToolRefusal(`no ${state} task matching '${text}'`, 'notFound')
  }
  if (others.length > 0) {
    const places = matches.map(({ path, content }) => `\n${path}\t${content}`).join('')
    throw new ToolRefusal(
      `'${text}' matches ${matches.length} ${state} tasks: give more of the text or --in <note>${places}`,
      'notFound',
    )
  }
  return only
}

import { addDaysIso } from '@kore/utils'
import {
  taskContentPriority,
  withTaskContentPriority,
  type TaskPriority,
} from '../indexing/task-priority'
import {
  formatTaskRepeat,
  nextOccurrenceContent,
  taskContentDueDate,
  taskContentRepeat,
} from '../indexing/task-repeat'
import { clearTaskDueDate, setTaskDueDate, setTaskDueTime } from '../markdown/edit'
import { dueDateLinkInContent, matchDueTimePrefix } from '../markdown/task-due'
import {
  APPROVE_RE,
  ASSIGNEE_RE,
  assigneeOf,
  readSharedTasks,
  readTaskLine,
  withoutMatch,
  type SharedTask,
  type TaskComment,
  type TaskState,
} from './shared-task'

/** Writing shared tasks: one line changed, every other byte of the note kept. */

const MARK_OF_STATE: Readonly<Record<TaskState, string>> = {
  todo: ' ',
  doing: '/',
  to_approve: '?',
  deferred: '>',
  done: 'x',
  cancelled: '-',
}

/** What to change on a task; an absent field stays as it is. */
export interface TaskPatch {
  readonly state?: TaskState
  readonly text?: string
  /** Null gives it back to the user. */
  readonly assignee?: string | null
  readonly dueDate?: string | null
  readonly dueTime?: string | null
  readonly priority?: TaskPriority | null
  readonly needsApproval?: boolean
  readonly comment?: TaskComment
}

/** `content` with the words in assignee position closed by a full stop, so they stay words. */
function mentionOnly(content: string): string {
  return assigneeOf(content) === null ? content : content.replace(ASSIGNEE_RE, '$&.')
}

/** Name the assignee before the due date, so every Kore version still reads the date. */
function withAssignee(content: string, name: string | null): string {
  const bare = assigneeOf(content) === null ? content : withoutMatch(content, ASSIGNEE_RE)
  if (name === null) {
    return mentionOnly(bare)
  }
  const due = dueDateLinkInContent(bare)
  const before = due === undefined ? bare : bare.slice(0, due.from).trimEnd()
  const after = due === undefined ? '' : bare.slice(due.from)
  const named = `${before} @${name} ${after}`.trim()
  // A date that opens the line has the words after it: the name goes last.
  return assigneeOf(named) === null || before === '' ? `${bare} @${name}` : named
}

/**
 * New words for a task, one line, before `stamps` are added. A closing `@name`
 * or date that says something else than its stamp is part of the sentence
 * ("Reply to @sam"): a full stop after it keeps it there.
 */
function wordsFor(text: string, stamps: TaskPatch): string {
  let words = oneLine(text)
  const named = assigneeOf(words)
  if (named !== null && named.toLowerCase() !== stamps.assignee?.toLowerCase()) {
    words = mentionOnly(words)
  }
  const due = dueDateLinkInContent(words)
  if (due !== undefined && stamps.dueDate !== undefined && due.date !== stamps.dueDate) {
    words = `${words.slice(0, due.to)}.${words.slice(due.to)}`
  }
  return words
}

function oneLine(text: string): string {
  return text.replaceAll(/\s+/g, ' ').trim()
}

function patchContent(content: string, patch: TaskPatch): string {
  let next = content
  if (patch.text !== undefined) {
    const stamps: TaskPatch = describeStamps(content)
    const repeat = taskContentRepeat(content)
    const words = wordsFor(patch.text, stamps)
    next = patchContent(
      repeat === null ? words : `${words} ${formatTaskRepeat(repeat) ?? ''}`,
      stamps,
    )
  }
  if (patch.assignee !== undefined) {
    next = withAssignee(next, patch.assignee)
  }
  if (patch.dueDate !== undefined) {
    next = patch.dueDate === null ? clearTaskDueDate(next) : setTaskDueDate(next, patch.dueDate)
  }
  if (patch.dueTime !== undefined) {
    next = setTaskDueTime(next, patch.dueTime)
  }
  if (patch.priority !== undefined) {
    next = withTaskContentPriority(next, patch.priority)
  }
  if (patch.needsApproval !== undefined) {
    next = withoutMatch(next, APPROVE_RE)
    if (patch.needsApproval) {
      next = `${next} #approve`
    }
  }
  return next
}

/** The stamps on `content`, as the patch that writes them on other words. */
function describeStamps(content: string): TaskPatch {
  const due = dueDateLinkInContent(content)
  return {
    assignee: assigneeOf(content),
    ...(due === undefined
      ? {}
      : {
          dueDate: due.date,
          dueTime: matchDueTimePrefix(content.slice(due.to))?.time ?? null,
        }),
    priority: taskContentPriority(content),
    needsApproval: APPROVE_RE.test(content),
  }
}

function formatComment(comment: TaskComment): string {
  return `${comment.at}, ${comment.by}: ${comment.text}`
}

/** The line a repeating task leaves below itself once done; none for any other. */
function nextOccurrence(lead: string, content: string, today: string, eol: string): string[] {
  const repeat = taskContentRepeat(content)
  return repeat === null
    ? []
    : [`${lead}[ ] ${nextOccurrenceContent(content, repeat, today)}${eol}`]
}

/**
 * `source` with only the mark of `task` changed, every other byte of its line
 * kept. Completing a repeating task adds its next occurrence, as
 * {@link patchSharedTask} does.
 */
export function setTaskState(
  source: string,
  task: SharedTask,
  state: TaskState,
  today: string,
): string {
  const lines = source.split('\n')
  const line = lines[task.line] ?? ''
  const parts = readTaskLine(task.raw)
  if (parts === null) {
    throw new Error('not a task line')
  }
  const { lead, content } = parts
  lines[task.line] = `${lead}[${MARK_OF_STATE[state]}]${line.slice(lead.length + '[ ]'.length)}`
  if (state === 'done') {
    const eol = line.endsWith('\r') ? '\r' : ''
    lines.splice(task.end, 0, ...nextOccurrence(lead, content, today, eol))
  }
  return lines.join('\n')
}

/**
 * `source` without the next occurrence that completing the repeating `task`
 * left below it. Null when there is none, or when it is no longer as it was
 * made: someone may be on it by now.
 */
export function withoutNextOccurrence(
  source: string,
  task: SharedTask,
  today: string,
): string | null {
  const next = readSharedTasks(source).find(({ line }) => line === task.end)
  const done = readTaskLine(task.raw)
  if (next === undefined || next.end !== next.line + 1 || done === null) {
    return null
  }
  // It may have been made on an earlier day: at the latest, the one before it is due.
  const due = taskContentDueDate(readTaskLine(next.raw)?.content ?? '')
  const eve = due === null ? today : addDaysIso(due, -1)
  const days = eve < today ? [today, eve] : [today]
  if (!days.some((day) => nextOccurrence(done.lead, done.content, day, '')[0] === next.raw)) {
    return null
  }
  return source
    .split('\n')
    .filter((_line, index) => index !== next.line)
    .join('\n')
}

/**
 * `source` with `patch` applied to `task` (as {@link readSharedTasks} just
 * read it from the same text), carrying `id` on its line. Completing a
 * repeating task adds its next occurrence below, counted from `today`.
 */
export function patchSharedTask(
  source: string,
  task: SharedTask,
  patch: TaskPatch,
  id: string,
  today: string,
): string {
  const lines = source.split('\n')
  const eol = lines[task.line]?.endsWith('\r') === true ? '\r' : ''
  const parts = readTaskLine(task.raw)
  if (parts === null) {
    throw new Error('not a task line')
  }
  const content = patchContent(parts.content, patch)
  const mark = patch.state === undefined ? parts.mark : MARK_OF_STATE[patch.state]
  const block = lines.slice(task.line, task.end)
  block[0] = `${parts.lead}[${mark}] ${content} ^${id}${eol}`
  if (patch.comment !== undefined) {
    // Under the task's words, where every Markdown reader nests a list.
    const outer = /^[ \t]*/.exec(parts.lead)?.[0] ?? ''
    const indent = outer + ' '.repeat(parts.lead.length - outer.length)
    const at = task.commentLine - task.line
    // A last line without a newline gets one, in the note's own ending.
    if (eol !== '' && block[at - 1]?.endsWith('\r') !== true) {
      block[at - 1] += eol
    }
    block.splice(at, 0, `${indent}- ${formatComment(patch.comment)}${eol}`)
  }
  if (patch.state === 'done') {
    block.push(...nextOccurrence(parts.lead, content, today, eol))
  }
  lines.splice(task.line, task.end - task.line, ...block)
  return lines.join('\n')
}

/** A new task's lines: the checkbox, then its details. */
export function newSharedTask(
  patch: TaskPatch & { readonly text: string },
  details: readonly string[],
  id: string,
): string[] {
  const { text, ...stamps } = patch
  const content = patchContent(wordsFor(text, stamps), stamps)
  return [
    `- [${MARK_OF_STATE[patch.state ?? 'todo']}] ${content} ^${id}`,
    ...details.map((detail) => `  - ${oneLine(detail)}`),
    ...(patch.comment === undefined ? [] : [`  - ${formatComment(patch.comment)}`]),
  ]
}

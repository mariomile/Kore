import { clearTaskDueDate, setTaskDueDate, setTaskDueTime } from '../markdown/edit'
import {
  stripTaskContentPriority,
  taskContentPriority,
  withTaskContentPriority,
  type TaskPriority,
} from '../indexing/task-priority'
import { nextOccurrenceContent, taskContentRepeat } from '../indexing/task-repeat'
import { indentOf, lineBlockId, scanLines } from '../markdown/block-ids'
import { splitFrontmatter } from '../markdown/frontmatter'
import { dueDateLinkInContent, matchDueTimePrefix } from '../markdown/task-due'

/**
 * The tasks the user and their agents share. A task is one checkbox line;
 * what is known about it is the list nested under that line, so it stays an
 * ordinary list in any Markdown editor:
 *
 * ```md
 * - [?] Proposal for Lume @ada [[2026-12-22]] #approve ^t7k2m9
 *   - Fixed price per project
 *   - 2026-12-22 10:42Z, Ada: three packages, ready
 * ```
 *
 * `@ada` is who has it (nobody: the user's own), `#approve` says only the
 * user may close it, `[?]` that it now waits for them, and `^id` finds it
 * again after an edit or a move. Pure string work, no parser: the Kore Cloud
 * Worker reads every open task on each call.
 */

export type TaskState = 'todo' | 'doing' | 'to_approve' | 'deferred' | 'done' | 'cancelled'

const STATE_OF_MARK: Readonly<Record<string, TaskState>> = {
  ' ': 'todo',
  '/': 'doing',
  '?': 'to_approve',
  '>': 'deferred',
  x: 'done',
  X: 'done',
  '-': 'cancelled',
}

const MARK_OF_STATE: Readonly<Record<TaskState, string>> = {
  todo: ' ',
  doing: '/',
  to_approve: '?',
  deferred: '>',
  done: 'x',
  cancelled: '-',
}

/** One dated line under a task: who wrote it, when, and what. */
export interface TaskComment {
  /** `YYYY-MM-DD HH:MMZ`, in UTC. */
  readonly at: string
  readonly by: string
  readonly text: string
}

export interface SharedTask {
  /** Index of the task's line in the note. */
  readonly line: number
  /** Index of the first line after everything nested under it. */
  readonly end: number
  /** The whole task line, as it stands in the note. */
  readonly raw: string
  readonly state: TaskState
  /** The words, without the stamps the other fields carry. */
  readonly text: string
  /** The `^id` that ends the line, or null for a task nobody has written to yet. */
  readonly id: string | null
  /** The `@name` that has it, or null for the user's own. */
  readonly assignee: string | null
  readonly dueDate: string | null
  readonly dueTime: string | null
  readonly priority: TaskPriority | null
  /** Only the user may close it. */
  readonly needsApproval: boolean
  readonly details: readonly string[]
  readonly comments: readonly TaskComment[]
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

const TASK_LINE_RE = /^([ \t]*(?:[-*+]|\d+[.)])[ \t]+)\[([ x/?>-])\](?:[ \t]+(.*))?$/i
const NAME = String.raw`\p{L}[\p{L}\p{N}_-]*`
/** The stamps that may follow an `@assignee` to the end of the line. */
const STAMPS = String.raw`(?:[ \t]+(?:\[\[[^\]\n]+\]\]|@\d{1,2}:\d{2}|@repeat\([^)\n]*\)|#[^\s#]+|!{1,2}))*[ \t]*$`
/** Only a name among the closing stamps is an assignee: "ask @ada about it" mentions her. */
const ASSIGNEE_RE = new RegExp(String.raw`(?:^|[ \t])@(${NAME})(?=${STAMPS})`, 'u')
const APPROVE_RE = /(?:^|[ \t])#approve(?![^\s#])/i
const COMMENT_RE = /^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}Z), ([^:]{1,60}): (.*)$/
const BULLET_RE = /^[ \t]*(?:[-*+]|\d+[.)])[ \t]+/

/** True for a name that can be written as an `@assignee`. */
export function isAssigneeName(name: string): boolean {
  return new RegExp(`^${NAME}$`, 'u').test(name) && name.toLowerCase() !== 'repeat'
}

function withoutMatch(content: string, pattern: RegExp): string {
  return content.replace(pattern, '').trim()
}

/** A task line taken apart; null when the line is not a task. */
function readLine(line: string) {
  const match = TASK_LINE_RE.exec(line)
  if (match === null) {
    return null
  }
  const full = (match[3] ?? '').trimEnd()
  const id = lineBlockId(full)
  const content = id === null ? full : full.slice(0, full.lastIndexOf('^')).trimEnd()
  return { lead: match[1] ?? '', mark: match[2] ?? ' ', content, id }
}

function assigneeOf(content: string): string | null {
  const name = ASSIGNEE_RE.exec(content)?.[1]
  return name === undefined || !isAssigneeName(name) ? null : name
}

/** The words of a task's content, without the stamps read into fields. */
function wordsOf(content: string): string {
  const unassigned = assigneeOf(content) === null ? content : withoutMatch(content, ASSIGNEE_RE)
  return stripTaskContentPriority(clearTaskDueDate(withoutMatch(unassigned, APPROVE_RE)))
}

/** Every checkbox line of a note outside frontmatter and fenced code, in order. */
export function readSharedTasks(source: string): SharedTask[] {
  const { body, bodyOffset } = splitFrontmatter(source)
  const first = source.slice(0, bodyOffset).split('\n').length - 1
  const lines = [...scanLines(body.split('\n').map((line) => line.replace(/\r$/, '')))]
  const tasks: SharedTask[] = []
  for (const [at, { line, fenced }] of lines.entries()) {
    const parts = fenced ? null : readLine(line)
    if (parts === null) {
      continue
    }
    const indent = indentOf(line)
    let end = at + 1
    for (let next = end; next < lines.length; next += 1) {
      const below = lines[next]?.line ?? ''
      if (below.trim() === '') {
        continue
      }
      if (indentOf(below) <= indent) {
        break
      }
      end = next + 1
    }
    const details: string[] = []
    const comments: TaskComment[] = []
    for (const { line: below } of lines.slice(at + 1, end)) {
      const text = below.replace(BULLET_RE, '').trim()
      const comment = COMMENT_RE.exec(text)
      if (comment !== null) {
        comments.push({ at: comment[1] ?? '', by: comment[2] ?? '', text: comment[3] ?? '' })
      } else if (text !== '') {
        details.push(text)
      }
    }
    const due = dueDateLinkInContent(parts.content)
    tasks.push({
      line: first + at,
      end: first + end,
      raw: line,
      state: STATE_OF_MARK[parts.mark] ?? 'todo',
      text: wordsOf(parts.content),
      id: parts.id,
      assignee: assigneeOf(parts.content),
      dueDate: due?.date ?? null,
      dueTime:
        due === undefined ? null : (matchDueTimePrefix(parts.content.slice(due.to))?.time ?? null),
      priority: taskContentPriority(parts.content),
      needsApproval: APPROVE_RE.test(parts.content),
      details,
      comments,
    })
  }
  return tasks
}

export function isOpenTask(task: SharedTask): boolean {
  return task.state !== 'done' && task.state !== 'cancelled'
}

/**
 * Whether the task belongs in the shared list. A bare checkbox in a note is a
 * checklist, not a task to manage: only one with a person, a date or a
 * priority counts, or one written in a daily note. An id counts too: the task
 * tools leave one on what they write, such as a task an agent gives the user.
 */
export function isListedTask(task: SharedTask, inDaily: boolean): boolean {
  return (
    inDaily ||
    task.id !== null ||
    task.assignee !== null ||
    task.dueDate !== null ||
    task.priority !== null
  )
}

/** Name the assignee before the due date, so every Kore version still reads the date. */
function withAssignee(content: string, name: string | null): string {
  const bare = assigneeOf(content) === null ? content : withoutMatch(content, ASSIGNEE_RE)
  if (name === null) {
    return bare
  }
  const due = dueDateLinkInContent(bare)
  const before = due === undefined ? bare : bare.slice(0, due.from).trimEnd()
  const after = due === undefined ? '' : bare.slice(due.from)
  const named = `${before} @${name} ${after}`.trim()
  // A date that opens the line has the words after it: the name goes last.
  return assigneeOf(named) === null || before === '' ? `${bare} @${name}` : named
}

function patchContent(content: string, patch: TaskPatch): string {
  let next = content
  if (patch.text !== undefined) {
    const stamps: TaskPatch = describeStamps(content)
    const repeat = /@repeat\([^)\n]*\)/.exec(content)?.[0]
    const words = patch.text.replaceAll(/\s+/g, ' ').trim()
    next = patchContent(repeat === undefined ? words : `${words} ${repeat}`, stamps)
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
  const parts = readLine(task.raw)
  if (parts === null) {
    throw new Error('not a task line')
  }
  const content = patchContent(parts.content, patch)
  const mark = patch.state === undefined ? parts.mark : MARK_OF_STATE[patch.state]
  const block = [`${parts.lead}[${mark}] ${content} ^${id}${eol}`]
  block.push(...lines.slice(task.line + 1, task.end))
  if (patch.comment !== undefined) {
    // Under the task's words, where every Markdown reader nests a list.
    const outer = /^[ \t]*/.exec(parts.lead)?.[0] ?? ''
    const indent = outer + ' '.repeat(parts.lead.length - outer.length)
    // A last line without a newline gets one, in the note's own ending.
    const last = block.length - 1
    if (eol !== '' && block[last]?.endsWith('\r') !== true) {
      block[last] += eol
    }
    block.push(`${indent}- ${formatComment(patch.comment)}${eol}`)
  }
  const repeat = patch.state === 'done' ? taskContentRepeat(content) : null
  if (repeat !== null) {
    block.push(`${parts.lead}[ ] ${nextOccurrenceContent(content, repeat, today)}${eol}`)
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
  const content = patchContent(text.replaceAll(/\s+/g, ' ').trim(), stamps)
  return [
    `- [${MARK_OF_STATE[patch.state ?? 'todo']}] ${content} ^${id}`,
    ...details.map((detail) => `  - ${detail.replaceAll(/\s+/g, ' ').trim()}`),
    ...(patch.comment === undefined ? [] : [`  - ${formatComment(patch.comment)}`]),
  ]
}

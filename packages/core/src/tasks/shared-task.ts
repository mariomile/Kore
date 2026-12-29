import {
  stripTaskContentPriority,
  taskContentPriority,
  type TaskPriority,
} from '../indexing/task-priority'
import { hiddenBlockIdTail, indentOf, lineBlockId, scanLines } from '../markdown/block-ids'
import { clearTaskDueDate } from '../markdown/edit'
import { splitFrontmatter } from '../markdown/frontmatter'
import {
  ASSIGNEE_NAME,
  TASK_STAMP,
  dueDateLinkInContent,
  matchDueTimePrefix,
} from '../markdown/task-due'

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

/** Where a task stands; written as the checkbox's mark. */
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

/**
 * What the line of every open task holds, for a host that looks for the notes
 * with one: any of these, wherever it is in the text. A box may end with a tab
 * or the line, so what comes after it is no part of the test.
 */
export const OPEN_TASK_BOXES: readonly string[] = Object.entries(STATE_OF_MARK)
  .filter(([, state]) => state !== 'done' && state !== 'cancelled')
  .map(([mark]) => `[${mark}]`)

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
  /** Index of the line a comment goes on: after what is under the task, before its subtasks. */
  readonly commentLine: number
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

const TASK_LINE_RE = /^([ \t]*(?:[-*+]|\d+[.)])[ \t]+)\[([ x/?>-])\](?:[ \t]+(.*))?$/i
/** Only a name among the closing stamps is an assignee: "ask @ada about it" mentions her. */
export const ASSIGNEE_RE = new RegExp(
  String.raw`(?:^|[ \t])@(${ASSIGNEE_NAME})(?=(?:[ \t]+(?:${TASK_STAMP}|@\d{1,2}:\d{2}|!{1,2}))*[ \t]*$)`,
  'u',
)
export const APPROVE_RE = /(?:^|[ \t])#approve(?![\p{L}\p{N}_/-])/iu
/** The longest name a comment is signed with. */
export const MAX_COMMENT_NAME = 60
const COMMENT_RE = new RegExp(
  String.raw`^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}Z), ([^:]{1,${MAX_COMMENT_NAME}}): (.*)$`,
)
/** A line that starts a block of its own; any other continues the paragraph above it. */
const BLOCK_START_RE =
  /^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]|#{1,6}[ \t]|>|```|~~~|\||(?:[-*_][ \t]*){3,}$)/
const BULLET_RE = /^[ \t]*(?:[-*+]|\d+[.)])[ \t]+/

/** True for a name that can be written as an `@assignee`. */
export function isAssigneeName(name: string): boolean {
  return new RegExp(`^${ASSIGNEE_NAME}$`, 'u').test(name) && name.toLowerCase() !== 'repeat'
}

/** `content` without what `pattern` finds, trimmed. */
export function withoutMatch(content: string, pattern: RegExp): string {
  return content.replace(pattern, '').trim()
}

/** A task line taken apart; null when the line is not a task. */
export function readTaskLine(line: string) {
  const match = TASK_LINE_RE.exec(line)
  if (match === null) {
    return null
  }
  const full = (match[3] ?? '').trimEnd()
  const tail = hiddenBlockIdTail(full)
  const id = tail === null ? null : lineBlockId(full)
  const content = tail === null ? full : full.slice(0, tail.start).trimEnd()
  return { lead: match[1] ?? '', mark: match[2] ?? ' ', content, id }
}

/** The name in assignee position, or null. */
export function assigneeOf(content: string): string | null {
  const name = ASSIGNEE_RE.exec(content)?.[1]
  return name === undefined || !isAssigneeName(name) ? null : name
}

/** The words of a task's content, without the stamps read into fields. */
function wordsOf(content: string): string {
  const unassigned = assigneeOf(content) === null ? content : withoutMatch(content, ASSIGNEE_RE)
  return stripTaskContentPriority(clearTaskDueDate(withoutMatch(unassigned, APPROVE_RE)))
}

type NoteLine = ReturnType<typeof scanLines> extends Iterable<infer Line> ? Line : never

function isTaskLine({ line, fenced }: NoteLine): boolean {
  return !fenced && TASK_LINE_RE.test(line)
}

/** The first line after the item that starts at `at`: its wrapped words and all nested under it. */
function blockEnd(lines: readonly NoteLine[], at: number): number {
  const indent = indentOf(lines[at]?.line ?? '')
  let end = at + 1
  for (let next = at + 1; next < lines.length; next += 1) {
    const line = lines[next]?.line ?? ''
    if (line.trim() === '') {
      continue
    }
    const wraps = next === end && !BLOCK_START_RE.test(line)
    if (indentOf(line) <= indent && !wraps) {
      break
    }
    end = next + 1
  }
  return end
}

/** The words of each line under a task, without the tasks nested there and what is under them. */
function ownLines(lines: readonly NoteLine[], at: number, end: number): string[] {
  const own: string[] = []
  for (let next = at + 1; next < end; next += 1) {
    const line = lines[next]
    if (line === undefined) {
      break
    }
    if (isTaskLine(line)) {
      next = blockEnd(lines, next) - 1
      continue
    }
    const text = line.line.replace(BULLET_RE, '').trim()
    if (text !== '') {
      own.push(text)
    }
  }
  return own
}

/** Every checkbox line of a note outside frontmatter and fenced code, in order. */
export function readSharedTasks(source: string): SharedTask[] {
  const { body, bodyOffset } = splitFrontmatter(source)
  const first = source.slice(0, bodyOffset).split('\n').length - 1
  const lines = [...scanLines(body.split('\n').map((line) => line.replace(/\r$/, '')))]
  const tasks: SharedTask[] = []
  for (const [at, { line, fenced }] of lines.entries()) {
    const parts = fenced ? null : readTaskLine(line)
    if (parts === null) {
      continue
    }
    const end = blockEnd(lines, at)
    const nested = lines.slice(at + 1, end).findIndex(isTaskLine)
    const commentAt = nested === -1 ? end : at + 1 + nested
    const details: string[] = []
    const comments: TaskComment[] = []
    for (const text of ownLines(lines, at, end)) {
      const comment = COMMENT_RE.exec(text)
      if (comment !== null) {
        comments.push({ at: comment[1] ?? '', by: comment[2] ?? '', text: comment[3] ?? '' })
      } else {
        details.push(text)
      }
    }
    const due = dueDateLinkInContent(parts.content)
    tasks.push({
      line: first + at,
      end: first + end,
      commentLine: first + commentAt,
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

/** Whether anything is left to do on it, the user's ok included. */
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

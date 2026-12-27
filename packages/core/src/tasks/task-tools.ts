import { z } from 'zod'
import { parseNote } from '../markdown/extract'
import { pasteTaskBlock } from '../markdown/task-move'
import {
  MAX_COMMENT_NAME,
  isListedTask,
  isOpenTask,
  readSharedTasks,
  type SharedTask,
  type TaskComment,
} from './shared-task'
import { newSharedTask } from './shared-task-edit'
import {
  ME,
  TaskToolError,
  USER,
  assigneeSlug,
  byUrgency,
  changeTask,
  describeTask,
  findTask,
  holds,
  tasksIn,
  type TaskCaller,
  type TaskVault,
} from './task-vault'

/**
 * The task tools agents get over MCP, so the user's agents share one list
 * with them: who has what, who is on it, what came out of it. Kore Cloud and
 * the `kore` CLI both serve this catalog over their own {@link TaskVault}.
 */

/** The arguments of a tool, as JSON Schema. */
export interface ToolInputSchema {
  readonly type: 'object'
  readonly properties: Readonly<Record<string, unknown>>
  readonly required?: readonly string[]
}

/** One tool of the catalog, for a host to serve over MCP. */
export interface TaskTool {
  readonly name: string
  readonly description: string
  readonly inputSchema: ToolInputSchema
  readonly writes: boolean
  /** Runs with the arguments as they came in. */
  readonly run: (vault: TaskVault, args: unknown, caller: TaskCaller) => Promise<unknown>
}

const DEFAULT_LIMIT = 50
const MAX_LIMIT = 200
/** Headings a note already keeps its tasks under. */
const TASKS_HEADING_RE = /^(?:tasks?|to-?dos?|to do)$/i

const agentField = z
  .string()
  .optional()
  .describe(
    'Your own name, as the user calls you ("Ada"). Pass it when several agents share this connection; otherwise the connection’s name is used.',
  )
const taskField = z.string().describe('The task’s id from list_tasks, or its exact words')
const dateField = z.iso.date().describe('YYYY-MM-DD')
const timeField = z
  .string()
  .regex(/^([01]?\d|2[0-3]):[0-5]\d$/, 'must be HH:MM')
  .describe('HH:MM, 24 hours; needs a due date')
const whyField = z
  .string()
  .optional()
  .describe('One short sentence on why, in the user’s language. Kore shows it next to the change.')
const lineField = z.string().trim().min(1)

function defineTool<Schema extends z.ZodType>(tool: {
  readonly name: string
  readonly description: string
  readonly input: Schema
  readonly writes: boolean
  readonly run: (vault: TaskVault, args: z.output<Schema>, caller: TaskCaller) => Promise<unknown>
}): TaskTool {
  const { $schema: _dialect, ...inputSchema } = z.toJSONSchema(tool.input, { io: 'input' })
  return {
    name: tool.name,
    description: tool.description,
    inputSchema: { ...inputSchema, type: 'object', properties: inputSchema.properties ?? {} },
    writes: tool.writes,
    run: async (vault, args, caller) => {
      const parsed = tool.input.safeParse(args)
      if (!parsed.success) {
        throw new TaskToolError(
          parsed.error.issues
            .map((issue) => `\`${issue.path.join('.') || 'arguments'}\`: ${issue.message}`)
            .join('; '),
        )
      }
      return await tool.run(vault, parsed.data, caller)
    },
  }
}

/** The calling agent: its `@assignee`, and the name its comments carry. */
function callerIdentity(args: { agent?: string | undefined }, caller: TaskCaller) {
  const name = (args.agent ?? caller.agent ?? '')
    .replaceAll(/[\s:]+/g, ' ')
    .trim()
    .slice(0, MAX_COMMENT_NAME)
    .trim()
  if (name === '') {
    throw new TaskToolError('Pass `agent`: your own name, so the task shows who has it.')
  }
  return { name, slug: assigneeSlug(name) }
}

/** An `assignee` argument as a slug; null is the user. */
function assigneeArgument(
  value: string,
  args: { agent?: string | undefined },
  caller: TaskCaller,
): string | null {
  const name = value.trim().toLowerCase()
  if (name === USER) {
    return null
  }
  return name === ME ? callerIdentity(args, caller).slug : assigneeSlug(value)
}

function comment(text: string, by: string, now: Date): TaskComment {
  const at = `${now.toISOString().slice(0, 16).replace('T', ' ')}Z`
  return { at, by, text: text.replaceAll(/\s+/g, ' ').trim() }
}

function refuseClosed(task: SharedTask): void {
  if (!isOpenTask(task)) {
    throw new TaskToolError(`"${task.text}" is already closed.`)
  }
}

/** Refuse when another agent has the task; the user's own is open to an agent they asked. */
function refuseOthers(task: SharedTask, slug: string): void {
  if (task.assignee !== null && !holds(task, slug)) {
    throw new TaskToolError(
      `"${task.text}" is with ${task.assignee}. Leave a comment with update_task, or pick another.`,
    )
  }
}

/** The catalog, reads and writes; a host offers the writes only to callers that may write. */
export const TASK_TOOLS: readonly TaskTool[] = [
  defineTool({
    name: 'list_tasks',
    description:
      'The open tasks of the user and their agents, most urgent first, each with who has it, its state (todo, doing, to_approve = waits for the user’s ok, deferred), due date, priority and note. Look at `assignee: "me"` when you start a session, and here before you create a task someone may already have.',
    input: z.object({
      assignee: z
        .string()
        .optional()
        .describe('"me", "user" (the person whose vault this is) or an agent’s name; default all'),
      state: z.enum(['todo', 'doing', 'to_approve', 'deferred']).optional(),
      due_by: dateField.optional().describe('YYYY-MM-DD: only tasks due on or before it'),
      note: z.string().optional().describe('Only tasks in this note: a date, path or title'),
      query: z.string().optional().describe('Only tasks whose text has all these words'),
      include_checklists: z
        .boolean()
        .optional()
        .describe('Also plain checkboxes in notes, with no person, date or priority'),
      limit: z.int().min(1).optional().describe(`Maximum results (default ${DEFAULT_LIMIT})`),
      agent: agentField,
    }),
    writes: false,
    run: async (vault, args, caller) => {
      const slug =
        args.assignee === undefined ? undefined : assigneeArgument(args.assignee, args, caller)
      const words = (args.query ?? '').toLowerCase().split(/\s+/).filter(Boolean)
      const notes =
        args.note === undefined ? await vault.openTaskNotes() : [await vault.findNote(args.note)]
      const tasks = tasksIn(notes)
        .filter(
          ({ note, task }) =>
            isOpenTask(task) &&
            (args.include_checklists === true || isListedTask(task, note.daily !== null)) &&
            (slug === undefined || holds(task, slug)) &&
            (args.state === undefined || task.state === args.state) &&
            (args.due_by === undefined || (task.dueDate !== null && task.dueDate <= args.due_by)) &&
            words.every((word) => task.text.toLowerCase().includes(word)),
        )
        .sort(byUrgency)
      const limit = Math.min(args.limit ?? DEFAULT_LIMIT, MAX_LIMIT)
      return { total: tasks.length, tasks: tasks.slice(0, limit).map(describeTask) }
    },
  }),
  defineTool({
    name: 'read_task',
    description:
      'One task with its details and everything agents wrote on it, closed tasks included (by id). Read it before you start working on it.',
    input: z.object({ task: taskField }),
    writes: false,
    run: async (vault, args) => {
      const found = await findTask(vault, args.task)
      return {
        ...describeTask(found),
        details: found.task.details,
        comments: found.task.comments,
      }
    },
  }),
  defineTool({
    name: 'create_task',
    description:
      'Record something to do, for yourself, another agent or the user. It becomes a checkbox in the note of its project, or in the Tasks note when you name none. Check list_tasks first so the same task is not there twice.',
    input: z.object({
      text: lineField.describe('What to do, in one line, in the user’s language'),
      assignee: z
        .string()
        .describe('"me", "user" (the person whose vault this is) or another agent’s name'),
      due: dateField.optional(),
      time: timeField.optional(),
      priority: z.enum(['high', 'medium']).optional(),
      note: z.string().optional().describe('The project’s note: a date, path or title'),
      details: z
        .array(lineField)
        .optional()
        .describe('What whoever takes it needs to know, one line each; link long text as [[Note]]'),
      approve: z
        .boolean()
        .optional()
        .describe(
          'True when only the user may close it: anything sent, published, paid or deleted for them',
        ),
      after_approval: lineField
        .optional()
        .describe('With approve: the last step once the user says yes, such as "send it to Lume"'),
      agent: agentField,
      why: whyField,
    }),
    writes: true,
    run: async (vault, args, caller) => {
      if (args.time !== undefined && args.due === undefined) {
        throw new TaskToolError('`time` needs `due`.')
      }
      if (args.after_approval !== undefined && args.approve !== true) {
        throw new TaskToolError('`after_approval` needs `approve: true`.')
      }
      const assignee = assigneeArgument(args.assignee, args, caller)
      const id = caller.newId
      const lines = newSharedTask(
        {
          text: args.text,
          assignee,
          ...(args.due === undefined ? {} : { dueDate: args.due }),
          ...(args.time === undefined ? {} : { dueTime: args.time }),
          ...(args.priority === undefined ? {} : { priority: args.priority }),
          needsApproval: args.approve === true,
        },
        [
          ...(args.details ?? []),
          ...(args.after_approval === undefined ? [] : [`Then: ${args.after_approval}`]),
        ],
        id,
      )
      const note =
        args.note === undefined ? await vault.tasksNote() : await vault.findNote(args.note)
      return await vault.edit(note.path, (source) => {
        const next = pasteTaskBlock(source, { lines }, tasksHeading(source))
        const created = readSharedTasks(next).find((task) => task.id === id)
        if (created === undefined) {
          throw new TaskToolError(
            `${note.path} ends inside a code block, so the task would read as code. Name another note.`,
          )
        }
        return {
          source: next,
          before: '',
          after: lines.join('\n'),
          result: describeTask({ note, task: created }),
        }
      })
    },
  }),
  defineTool({
    name: 'claim_task',
    description:
      'Say you are working on a task, before you start: it becomes yours, in progress. Refused when another agent has it, so two never do the same work; `already_yours` means a session under your name started it, so read it first. Take one of the user’s own tasks only when they asked you to.',
    input: z.object({ task: taskField, agent: agentField, why: whyField }),
    writes: true,
    run: async (vault, args, caller) => {
      const { slug } = callerIdentity(args, caller)
      return await changeTask(
        vault,
        args.task,
        caller,
        (task) => {
          refuseClosed(task)
          refuseOthers(task, slug)
          if (task.state === 'to_approve') {
            throw new TaskToolError(`"${task.text}" is done and waits for the user’s ok.`)
          }
          return { state: 'doing', assignee: slug }
        },
        (before) =>
          before.state === 'doing' && holds(before, slug) ? { already_yours: true } : {},
      )
    },
  }),
  defineTool({
    name: 'update_task',
    description:
      'Change your open task, or write on anyone’s. Leave a comment when you make progress, get stuck or stop halfway, so whoever reads it next knows where it stands. Give it to someone else with `assignee` and a comment that says what is left.',
    input: z.object({
      task: taskField,
      comment: lineField.optional().describe('What happened, in one or two sentences'),
      assignee: z
        .string()
        .optional()
        .describe('Hand it over: "user" or an agent’s name. Needs a comment'),
      state: z
        .enum(['todo', 'doing', 'deferred'])
        .optional()
        .describe('Close a task with complete_task instead'),
      text: lineField.optional().describe('New words for the task'),
      due: dateField.nullable().optional().describe('YYYY-MM-DD, or null to clear it'),
      time: timeField.nullable().optional(),
      priority: z.enum(['high', 'medium']).nullable().optional(),
      agent: agentField,
      why: whyField,
    }),
    writes: true,
    run: async (vault, args, caller) => {
      const { name, slug } = callerIdentity(args, caller)
      const { comment: text, assignee: to, state, due, time, priority } = args
      const assignee = to === undefined ? undefined : assigneeArgument(to, args, caller)
      if (assignee !== undefined && assignee !== slug && text === undefined) {
        throw new TaskToolError('Handing a task over needs a `comment` that says what is left.')
      }
      return await changeTask(vault, args.task, caller, (task) => {
        refuseClosed(task)
        // Anyone may comment or reschedule; the rest is for whoever has the task.
        if (state !== undefined || assignee !== undefined || args.text !== undefined) {
          refuseOthers(task, slug)
        }
        if (args.text !== undefined && task.state === 'to_approve' && state === undefined) {
          throw new TaskToolError(
            `"${task.text}" waits for the user’s ok as it reads now. Take it back with state "doing" to change it.`,
          )
        }
        // Giving the user a task that waits for their ok leaves it waiting.
        const moves =
          assignee !== undefined &&
          !holds(task, assignee) &&
          !(assignee === null && task.state === 'to_approve')
        if (typeof time === 'string' && (due === undefined ? task.dueDate : due) === null) {
          throw new TaskToolError('`time` needs a due date.')
        }
        return {
          ...(state === undefined ? (moves ? { state: 'todo' } : {}) : { state }),
          ...(assignee === undefined ? {} : { assignee }),
          ...(args.text === undefined ? {} : { text: args.text }),
          ...(due === undefined ? {} : { dueDate: due }),
          ...(time === undefined ? {} : { dueTime: time }),
          ...(priority === undefined ? {} : { priority }),
          ...(text === undefined ? {} : { comment: comment(text, name, caller.now) }),
        }
      })
    },
  }),
  defineTool({
    name: 'complete_task',
    description:
      'Close your task and write what came out of it. Close one of the user’s own only when they asked you to do it. A task marked `approve` does not close: it goes to the user for their ok (state to_approve), and after that comes back to you if a last step is left.',
    input: z.object({
      task: taskField,
      outcome: lineField.describe(
        'What you did and where the result is, in one or two sentences; link notes as [[Note]]',
      ),
      agent: agentField,
      why: whyField,
    }),
    writes: true,
    run: async (vault, args, caller) => {
      const { name, slug } = callerIdentity(args, caller)
      return await changeTask(vault, args.task, caller, (task) => {
        refuseClosed(task)
        refuseOthers(task, slug)
        return {
          state: task.needsApproval ? 'to_approve' : 'done',
          comment: comment(args.outcome, name, caller.now),
        }
      })
    },
  }),
]

/** The heading a note keeps its tasks under, or null: the task goes at the end. */
function tasksHeading(source: string): string | null {
  const heading = parseNote({ path: '', source }).headings.find(
    ({ topLevel, level, text }) => topLevel && level >= 2 && TASKS_HEADING_RE.test(text),
  )
  return heading?.text ?? null
}

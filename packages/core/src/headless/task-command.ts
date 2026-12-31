import { z } from 'zod'
import { ToolRefusal } from '../agent-tools/tool-refusal'
import { toAppError } from '../errors'
import { collisionStem, noteFileStemForTitle, notePath } from '../graph/paths'
import { call } from '../ipc/invoke'
import { newBlockId } from '../markdown/block-ids'
import { OPEN_TASK_BOXES } from '../tasks/shared-task'
import { TASK_TOOLS } from '../tasks/task-tools'
import {
  TASKS_NOTE,
  refuseApproval,
  type TaskEdit,
  type TaskNote,
  type TaskVault,
} from '../tasks/task-vault'
import { tickTask } from './tick-task'

/** What the CLI asks for: one task tool, a task ticked by its words, or whether a free edit may stand. */
const requestSchema = z.discriminatedUnion('kind', [
  z.object({
    kind: z.literal('tool'),
    tool: z.string(),
    arguments: z.unknown(),
    agent: z.string().nullable(),
    newId: z.string().nullable(),
  }),
  z.object({
    kind: z.literal('tick'),
    text: z.string(),
    note: z.string().nullable(),
    undo: z.boolean(),
    byAgent: z.boolean(),
    today: z.string(),
  }),
  z.object({ kind: z.literal('checkEdit'), before: z.string(), after: z.string() }),
])

const noteSchema = z.object({
  path: z.string(),
  title: z.string(),
  daily: z.string().nullable(),
  source: z.string(),
})

/** Tries at an edit that others keep getting in front of. */
const MAX_ATTEMPTS = 5

/** The vault's files as the task tools read and write them, over the CLI's commands. */
const fileTaskVault: TaskVault = {
  openTaskNotes: async () => await notesWith(OPEN_TASK_BOXES),
  notesWithId: async (id) => await notesWith([`^${id}`]),
  findNote,
  tasksNote: async () => {
    try {
      return await findNote(TASKS_NOTE)
    } catch (error) {
      if (toAppError(error).kind !== 'notFound') {
        throw error
      }
      return await createTasksNote()
    }
  },
  edit: async <Result extends object>(path: string, edit: (source: string) => TaskEdit<Result>) => {
    for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt += 1) {
      const { source: expected } = await findNote(path)
      const { source, result } = edit(expected)
      if (await call('task_write', { path, expected, source }, z.boolean())) {
        return result
      }
    }
    throw new ToolRefusal(`${path} keeps changing. Try again.`)
  },
}

/** A new Tasks note, under the first name that no private note holds. */
async function createTasksNote(): Promise<TaskNote> {
  const stem = noteFileStemForTitle(TASKS_NOTE)
  for (let ordinal = 1; ; ordinal += 1) {
    const note = await call(
      'task_note_create',
      { path: notePath(collisionStem(stem, ordinal)), source: `# ${TASKS_NOTE}\n` },
      noteSchema.nullable(),
    )
    if (note !== null) {
      return note
    }
  }
}

async function findNote(reference: string): Promise<TaskNote> {
  return await call('task_note', { reference }, noteSchema)
}

async function notesWith(containsAny: readonly string[]): Promise<TaskNote[]> {
  return await call('task_notes', { containsAny }, z.array(noteSchema))
}

/** The notes to look in: the one named, else all that may hold a task to tick. */
async function tickableNotes(request: {
  readonly note: string | null
  readonly undo: boolean
}): Promise<readonly TaskNote[]> {
  if (request.note !== null) {
    return [await findNote(request.note)]
  }
  return await (request.undo ? notesWith(['[x]', '[X]']) : fileTaskVault.openTaskNotes())
}

/** Do what the CLI asked and hand back the result, or why it was refused. */
export async function runTaskCommand(): Promise<void> {
  const request = await call('task_request', {}, requestSchema)
  let result: unknown
  try {
    result = await answer(request)
  } catch (error) {
    const { kind, message } = error instanceof ToolRefusal ? error : toAppError(error)
    if (kind !== 'refused' && kind !== 'notFound') {
      throw error
    }
    await call('task_refused', { kind, message }, z.null())
    return
  }
  await call('task_result', { result: result ?? null }, z.null())
}

async function answer(request: z.output<typeof requestSchema>): Promise<unknown> {
  if (request.kind === 'checkEdit') {
    return refuseApproval(request.before, request.after)
  }
  if (request.kind === 'tick') {
    return await tickTask(fileTaskVault, await tickableNotes(request), request)
  }
  const tool = TASK_TOOLS.find(({ name }) => name === request.tool)
  if (tool === undefined) {
    throw new ToolRefusal(`There is no task tool "${request.tool}".`)
  }
  return await tool.run(fileTaskVault, request.arguments, {
    agent: request.agent,
    now: new Date(),
    newId: request.newId ?? newBlockId(),
  })
}

import { z } from 'zod'
import { errorMessage } from '../errors'
import { TASK_TOOLS } from '../tasks/task-tools'
import {
  TASKS_NOTE,
  TaskToolError,
  refuseApproval,
  type TaskEdit,
  type TaskNote,
  type TaskVault,
} from '../tasks/task-vault'
import { callHost, type HostCall } from './host-call'

/** What the CLI asks for: one task tool, or whether a free edit may stand. */
const requestSchema = z.discriminatedUnion('kind', [
  z.object({
    kind: z.literal('tool'),
    tool: z.string(),
    arguments: z.unknown(),
    agent: z.string().nullable(),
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
function fileTaskVault(call: HostCall): TaskVault {
  const note = (reference: string): TaskNote =>
    noteSchema.parse(callHost(call, 'task_note', { reference }))
  const notes = (id: string | null): TaskNote[] =>
    z.array(noteSchema).parse(callHost(call, 'task_notes', { id }))
  return {
    openTaskNotes: async () => notes(null),
    notesWithId: async (id) => notes(id),
    findNote: async (reference) => note(reference),
    tasksNote: async () =>
      noteSchema.parse(callHost(call, 'task_note_or_new', { title: TASKS_NOTE })),
    edit: async <Result>(path: string, edit: (source: string) => TaskEdit<Result>) => {
      for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt += 1) {
        const { source: expected } = note(path)
        const { source, result } = edit(expected)
        if (z.boolean().parse(callHost(call, 'task_write', { path, expected, source }))) {
          return result
        }
      }
      throw new TaskToolError(`${path} keeps changing. Try again.`)
    },
  }
}

/** Do what the CLI asked and hand back the result, or why it was refused. */
export async function runTaskCommand(call: HostCall): Promise<void> {
  const request = requestSchema.parse(callHost(call, 'task_request', {}))
  try {
    callHost(call, 'task_result', { result: (await answer(request, call)) ?? null })
  } catch (error) {
    callHost(call, 'task_refused', { message: errorMessage(error) })
  }
}

async function answer(request: z.output<typeof requestSchema>, call: HostCall): Promise<unknown> {
  if (request.kind === 'checkEdit') {
    return refuseApproval(request.before, request.after)
  }
  const tool = TASK_TOOLS.find(({ name }) => name === request.tool)
  if (tool === undefined) {
    throw new TaskToolError(`There is no task tool "${request.tool}".`)
  }
  return await tool.run(fileTaskVault(call), request.arguments, {
    agent: request.agent,
    now: new Date(),
  })
}

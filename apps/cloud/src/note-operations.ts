import { foldKey } from '@kore/core/markdown/keys'
import type { Caller, OwnWrite } from './caller'
import { resolveNoteToWrite } from './note-writes'
import type { WriteTool } from './receipt-tools'
import { batchKey } from './receipts'
import type { NoteStore } from './store'
import { type Args, type Tool, WRITES, recordArg, requiredArg, stringArg, whySchema } from './tool'
import { ToolError, type ToolErrorCode, toToolError } from './tool-error'
import type { WriteAnswer } from './write-call'

/**
 * Many note writes in one call. Each operation is a call of the write tool it
 * names, with its own receipt and its own transaction: one that fails leaves
 * the others alone, except those on the same note, which are skipped because
 * they were meant to follow it, and all of the rest when the database is in
 * trouble. So no note is ever half written, and the batch sent again under its
 * key only does what is still missing.
 */

/** Most operations in one batch, and the most text in it: what a Worker can write in one request. */
const MAX_OPERATIONS = 20
const MAX_CHARACTERS = 100_000

/** Longest key of a batch, and longest id in it: together they make the key of an operation. */
const MAX_KEY = 120
const MAX_ID = 60

type Outcome = 'conflict' | 'invalid' | 'retryable' | 'unknown'

/** What a refusal means for the operation; the ones left out are `invalid`. */
const OUTCOMES: Partial<Record<ToolErrorCode, Outcome>> = {
  ALREADY_EXISTS: 'conflict',
  IDEMPOTENCY_CONFLICT: 'conflict',
  REVISION_CONFLICT: 'conflict',
  SCHEMA_CHANGED: 'conflict',
  TEMPORARY: 'retryable',
  ALLOWANCE: 'retryable',
  OUTCOME_UNKNOWN: 'unknown',
}

/** One operation of a batch: a call of `tool`. */
interface NoteOperation {
  readonly id: string
  readonly tool: WriteTool
  readonly args: Args
}

function nameKey(name: string): string {
  return foldKey(name.trim().replace(/\.md$/i, ''))
}

/** The names `args` give the notes they are for: titles, dates or paths. */
function namesIn(args: Args): string[] {
  return ['note', 'title', 'from', 'to', 'path'].flatMap((key) => {
    const name = args[key]
    return typeof name === 'string' ? [name] : []
  })
}

/** The path of the note `args` change, when they name one that is there: it may go by its title. */
async function pathIn(store: NoteStore, { note }: Args): Promise<string[]> {
  if (typeof note !== 'string') {
    return []
  }
  try {
    return [(await resolveNoteToWrite(store, note)).path]
  } catch (cause) {
    if (cause instanceof ToolError) {
      return []
    }
    throw cause
  }
}

/** The notes no operation may write to any more, under every name they go by, and what stopped them. */
class StoppedNotes {
  readonly #by = new Map<string, string>()
  /** Stopped operations whose note's path was not looked up yet: most batches never need it. */
  #unresolved: { args: Args; id: string }[] = []

  /** Stop the notes `args` are about, because of operation `id`. */
  add(args: Args, id: string): void {
    this.#name(namesIn(args), id)
    this.#unresolved.push({ args, id })
  }

  /** The operation that keeps one with `args` from being run, or undefined. */
  async stopper(store: NoteStore, args: Args): Promise<string | undefined> {
    if (this.#by.size === 0) {
      return undefined
    }
    const named = this.#find(namesIn(args))
    if (named !== undefined) {
      return named
    }
    for (const { id, args: stopped } of this.#unresolved.splice(0)) {
      this.#name(await pathIn(store, stopped), id)
    }
    return this.#find(await pathIn(store, args))
  }

  #name(names: readonly string[], id: string): void {
    for (const name of names) {
      this.#by.set(nameKey(name), id)
    }
  }

  #find(names: readonly string[]): string | undefined {
    return names.map((name) => this.#by.get(nameKey(name))).find((id) => id !== undefined)
  }
}

function readOperation(item: unknown, index: number, tools: readonly WriteTool[]): NoteOperation {
  const { op, id: _id, ...args } = recordArg({ operation: item }, 'operation')
  const id = stringArg({ id: _id }, 'id') ?? String(index + 1)
  const tool = tools.find(({ name }) => name === op)
  if (tool === undefined) {
    throw new ToolError(
      `operations[${index}]: \`op\` must be one of ${tools.map(({ name }) => name).join(', ')}`,
    )
  }
  if (id.trim() === '' || id.length > MAX_ID) {
    throw new ToolError(`operations[${index}]: \`id\` must have 1 to ${MAX_ID} characters`)
  }
  return { id, tool, args }
}

function readOperations(value: unknown, tools: readonly WriteTool[]): NoteOperation[] {
  if (!Array.isArray(value) || value.length === 0 || value.length > MAX_OPERATIONS) {
    throw new ToolError(`\`operations\` must be a list of 1 to ${MAX_OPERATIONS} operations`)
  }
  if (JSON.stringify(value).length > MAX_CHARACTERS) {
    throw new ToolError(
      `The operations hold more than ${MAX_CHARACTERS} characters. Nothing was written: send them in smaller batches.`,
      'LIMIT',
    )
  }
  const operations = value.map((item: unknown, index) => readOperation(item, index, tools))
  if (new Set(operations.map(({ id }) => id)).size < operations.length) {
    throw new ToolError('Two operations have the same `id`. Nothing was written.')
  }
  return operations
}

/** Add what one operation wrote to the batch's own writes, which a move carries to the new path. */
function noteOwnWrite(
  ownWrites: Map<string, OwnWrite>,
  { from }: Args,
  { path, previous_revision: before, revision: to }: WriteAnswer,
): void {
  if (path === undefined || before === undefined || to === undefined) {
    return
  }
  const earlier = ownWrites.get(typeof from === 'string' ? from.trim() : path)
  ownWrites.set(path, { from: earlier?.to === before ? earlier.from : before, to })
}

async function runInOrder(
  store: NoteStore,
  operations: readonly NoteOperation[],
  caller: Caller,
): Promise<object[]> {
  const stopped = new StoppedNotes()
  const ownWrites = new Map<string, OwnWrite>()
  const results: object[] = []
  /** The operation the database broke on: the ones after it would break too. */
  let brokenBy: string | undefined
  for (const { id, tool, args } of operations) {
    try {
      const after = brokenBy ?? (await stopped.stopper(store, args))
      if (after !== undefined) {
        stopped.add(args, after)
        results.push({ id, outcome: 'skipped', after })
        continue
      }
      const answer = await tool.run(store, args, { ...caller, ownWrites })
      noteOwnWrite(ownWrites, args, answer)
      results.push({ id, ...answer })
      if (answer.outcome === 'preview') {
        // The note is not as this operation would leave it, so one that follows can't be tried.
        stopped.add(args, id)
      }
    } catch (cause) {
      const { message, code, details } = toToolError(tool.name, cause)
      const outcome = OUTCOMES[code] ?? 'invalid'
      results.push({ id, outcome, code, message, ...details })
      if (outcome === 'retryable' || outcome === 'unknown') {
        brokenBy = id
      }
      stopped.add({ ...args, path: details.path }, id)
    }
  }
  return results
}

/** The tool that makes several calls of `tools`, the ones that write notes. */
export function batchTool(tools: readonly WriteTool[]): Tool {
  return {
    name: 'apply_note_operations',
    description: `Several note writes in one call, up to ${MAX_OPERATIONS}, done in order: use it instead of a call per note. Each goes in on its own: one that fails changes nothing, and only the later ones on the same note are skipped (all of them when Kore Cloud itself is in trouble). Each has an outcome: applied, unchanged, conflict, invalid, retryable, unknown, skipped. After an error or a lost answer send the same batch with the same key: what went in is not written again. A dry run tries only the first operation on each note.`,
    inputSchema: {
      type: 'object',
      properties: {
        operations: {
          type: 'array',
          maxItems: MAX_OPERATIONS,
          description:
            '`op` and the arguments of that tool, and an `id` of your own if you like. An expected_revision is the one you read before the batch',
          items: {
            type: 'object',
            properties: {
              op: { type: 'string', enum: tools.map(({ name }) => name) },
              id: { type: 'string' },
            },
            required: ['op'],
          },
        },
        idempotency_key: { type: 'string', description: 'Your own key for this batch' },
        dry_run: { type: 'boolean', description: 'true: writes nothing' },
        why: whySchema,
      },
      required: ['operations', 'idempotency_key'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      const key = requiredArg(args, 'idempotency_key')
      if (key.length > MAX_KEY) {
        throw new ToolError(`\`idempotency_key\` must have at most ${MAX_KEY} characters`)
      }
      const operations = readOperations(args.operations, tools).map((operation) => ({
        ...operation,
        args: {
          why: args.why,
          ...operation.args,
          dry_run: args.dry_run,
          idempotency_key: batchKey(key, operation.id),
        },
      }))
      return { results: await runInOrder(store, operations, caller) }
    },
  }
}

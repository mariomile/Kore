import { z } from 'zod'
import { foldKey } from '@kore/core/markdown/keys'
import type { Caller } from './caller'
import { resolveNoteToWrite } from './note-writes'
import { receiptOwner } from './operations'
import { OwnWrites } from './own-writes'
import type { WriteTool } from './receipt-tools'
import { batchKey } from './receipts'
import type { NoteStore } from './store'
import { type Args, type Tool, WRITES, requiredArg, whySchema } from './tool'
import { ToolError, type ToolErrorCode, reportFailure } from './tool-error'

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

/** What a refused operation means for its caller, and for the batch. */
interface Failure {
  readonly outcome: 'conflict' | 'invalid' | 'retryable' | 'unknown' | 'failed'
  /** Whether the operations after it would fail too, whatever note they are for. */
  readonly stopsBatch?: true
}

const FAILURES: Record<ToolErrorCode, Failure> = {
  VALIDATION: { outcome: 'invalid' },
  NOT_FOUND: { outcome: 'invalid' },
  AMBIGUOUS_TITLE: { outcome: 'invalid' },
  UNKNOWN_TYPE: { outcome: 'invalid' },
  PERMISSION: { outcome: 'invalid' },
  LIMIT: { outcome: 'invalid' },
  STALE_CURSOR: { outcome: 'invalid' },
  ALREADY_EXISTS: { outcome: 'conflict' },
  SCHEMA_CHANGED: { outcome: 'conflict' },
  REVISION_CONFLICT: { outcome: 'conflict' },
  IDEMPOTENCY_CONFLICT: { outcome: 'conflict' },
  CONTENDED: { outcome: 'retryable' },
  TEMPORARY: { outcome: 'retryable', stopsBatch: true },
  ALLOWANCE: { outcome: 'retryable', stopsBatch: true },
  OUTCOME_UNKNOWN: { outcome: 'unknown', stopsBatch: true },
  INTERNAL: { outcome: 'failed' },
}

/** Arguments of the write tools that a batch takes once, for all of its operations. */
const OF_THE_BATCH: ReadonlySet<string> = new Set(['idempotency_key', 'dry_run'])

/** One operation of a batch: a call of `tool`. */
interface NoteOperation {
  readonly id: string
  readonly tool: WriteTool
  readonly args: Args
}

/** Read the operations of a batch, or refuse all of it. */
function readOperations(value: unknown, tools: readonly WriteTool[]): NoteOperation[] {
  const byName = new Map(tools.map((tool) => [tool.name, tool]))
  const operationSchema = z.looseObject({
    op: z.enum([...byName.keys()]),
    id: z.string().trim().min(1).max(MAX_ID).optional(),
  })
  const { data, error } = z.array(operationSchema).min(1).max(MAX_OPERATIONS).safeParse(value)
  if (data === undefined) {
    throw new ToolError(
      `\`operations\` must be a list of 1 to ${MAX_OPERATIONS} operations. Nothing was written.\n${z.prettifyError(error)}`,
    )
  }
  if (JSON.stringify(data).length > MAX_CHARACTERS) {
    throw new ToolError(
      `The operations hold more than ${MAX_CHARACTERS} characters. Nothing was written: send them in smaller batches.`,
      'LIMIT',
    )
  }
  const operations = data.flatMap(({ op, id, ...args }, index) => {
    const tool = byName.get(op)
    return tool === undefined ? [] : [{ id: id ?? String(index + 1), tool, args }]
  })
  for (const { id, tool, args } of operations) {
    const takes = Object.keys(tool.inputSchema.properties).filter((name) => !OF_THE_BATCH.has(name))
    const stray = Object.keys(args).find((name) => !takes.includes(name))
    if (stray !== undefined) {
      throw new ToolError(
        OF_THE_BATCH.has(stray)
          ? `Operation "${id}" has its own \`${stray}\`: pass it once, beside \`operations\`. Nothing was written.`
          : `Operation "${id}" has \`${stray}\`, which ${tool.name} does not take: ${takes.join(', ')}. Nothing was written.`,
      )
    }
  }
  const ids = operations.map(({ id }) => id)
  const twice = ids.find((id, index) => ids.indexOf(id) < index)
  if (twice !== undefined) {
    throw new ToolError(
      `Two operations have the id "${twice}"; one without an id goes by its number. Nothing was written.`,
    )
  }
  return operations
}

/** The names `args` give the notes they are for: titles, dates or paths. */
function namesIn(args: Args): string[] {
  return ['note', 'title', 'from', 'to'].flatMap((key) => {
    const name = args[key]
    return typeof name === 'string' ? [name] : []
  })
}

/** Every name of the notes `args` are for: the ones given, and the path of the note that is there. */
async function allNamesOf(store: NoteStore, args: Args): Promise<string[]> {
  const given = namesIn(args)
  if (typeof args.note !== 'string') {
    return given
  }
  try {
    const { path } = await resolveNoteToWrite(store, args.note)
    return [...given, path]
  } catch (cause) {
    if (cause instanceof ToolError) {
      return given
    }
    throw cause
  }
}

/** The paths of the notes a refusal was about: the one in the way, or those of one title. */
function pathsIn({ path, paths }: ToolError['details']): string[] {
  return [path, ...(Array.isArray(paths) ? paths : [])].filter((name) => typeof name === 'string')
}

/** One name for all the ways to write it. */
function nameKey(name: string): string {
  return foldKey(name.trim().replace(/\.md$/i, ''))
}

async function runInOrder(
  store: NoteStore,
  operations: readonly NoteOperation[],
  caller: Caller,
  ownWrites: OwnWrites,
): Promise<object[]> {
  const results: object[] = []
  /** The notes no operation may write to any more, by each of their names, and what stopped them. */
  const stoppedBy = new Map<string, string>()
  const stop = (names: readonly string[], id: string): void => {
    for (const name of names) {
      stoppedBy.set(nameKey(name), id)
    }
  }
  /** Failed operations whose notes are still to be stopped by their paths, once another one follows. */
  const failed: NoteOperation[] = []
  /** The operation that shows the rest can't be done either. */
  let brokenBy: string | undefined

  for (const operation of operations) {
    const { id, tool, args } = operation
    if (brokenBy !== undefined) {
      results.push({ id, outcome: 'skipped', after: brokenBy })
      continue
    }
    try {
      for (const earlier of failed.splice(0)) {
        stop(await allNamesOf(store, earlier.args), earlier.id)
      }
      const names = stoppedBy.size === 0 ? [] : await allNamesOf(store, args)
      const after = names.map((name) => stoppedBy.get(nameKey(name))).find(Boolean)
      if (after !== undefined) {
        stop(names, after)
        results.push({ id, outcome: 'skipped', after })
        continue
      }
      const answer = await tool.run(store, args, { ...caller, ownWrites })
      results.push({ id, ...answer })
      if (answer.outcome === 'preview') {
        // Its notes are not as it would leave them, so one that follows can't be tried.
        stop([...namesIn(args), ...answer.writes.map(({ path }) => path)], id)
      }
    } catch (cause) {
      const { message, code, details } = reportFailure(tool.name, cause)
      const { outcome, stopsBatch } = FAILURES[code]
      results.push({ id, outcome, code, message, ...details })
      if (stopsBatch === true) {
        brokenBy = id
      } else {
        stop(pathsIn(details), id)
        failed.push(operation)
      }
    }
  }
  return results
}

/** The tool that makes several calls of `tools`, the ones that write notes. */
export function batchTool(tools: readonly WriteTool[]): Tool {
  return {
    name: 'apply_note_operations',
    description: `Several note writes in one call, up to ${MAX_OPERATIONS} and ${MAX_CHARACTERS} characters, done in order: use it instead of a call per note. Each goes in on its own: after one that fails only the later ones on the same note are skipped (all of them when Kore Cloud itself is in trouble). Each has an outcome: applied, unchanged, conflict, invalid, retryable, unknown, failed, skipped; only applied has changed anything, and unknown may have. After an error or a lost answer send the same batch with the same key: what went in is not written again. A dry run tries only the first operation on each note.`,
    inputSchema: {
      type: 'object',
      properties: {
        operations: {
          type: 'array',
          maxItems: MAX_OPERATIONS,
          description:
            '`op` and the arguments of that tool but idempotency_key and dry_run, and an `id` of your own if you like. An expected_revision is the one you read before the batch',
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
      // Sent again, some are in already: an operation before one of those has its writes to know of.
      const written = await store.receipts(receiptOwner(caller)).ofBatch(key)
      const receipts = new Map(written.map(({ id, receipt }) => [id, receipt]))
      const ownWrites = new OwnWrites()
      for (const { id } of operations) {
        const receipt = receipts.get(id)
        if (receipt !== undefined) {
          ownWrites.add(receipt)
        }
      }
      return { results: await runInOrder(store, operations, caller, ownWrites) }
    },
  }
}

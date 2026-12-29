import { z } from 'zod'
import { foldKey } from '@kore/core/markdown/keys'
import { outcomeOf } from './call-trace'
import type { ToolCaller } from './caller'
import { resolveNoteToWrite } from './note-writes'
import { receiptOwner } from './operations'
import { OwnWrites } from './own-writes'
import type { NoteStore } from './store'
import { type Args, type Tool, cloudTool, keyArg, optional, whyArg } from './tool'
import { FAILURES, ToolError, reportFailure } from './tool-error'
import { runWrite } from './write-call'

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

/** Arguments a batch takes once, for all of its operations. */
const OF_THE_BATCH = ['idempotency_key', 'dry_run'] as const

/** One operation of a batch: a call of `tool`. */
interface NoteOperation {
  readonly id: string
  readonly tool: Tool
  readonly args: Args
}

const HOW_MANY = `must hold 1 to ${MAX_OPERATIONS} operations`

/** The operations of a batch of `tools`: each one's arguments are its tool's to read. */
function operationsArg(tools: readonly Tool[]) {
  const operation = z.looseObject({
    op: z.enum(tools.map(({ name }) => name)),
    id: optional(z.string().trim().min(1).max(MAX_ID)),
  })
  return z.array(operation).min(1, HOW_MANY).max(MAX_OPERATIONS, HOW_MANY)
}

/** Refuse the arguments of an operation that its tool would refuse. */
function checkOperation({ id, tool, args }: NoteOperation): void {
  const shared = OF_THE_BATCH.find((name) => name in args)
  if (shared !== undefined) {
    throw new ToolError(
      `Operation "${id}" has its own \`${shared}\`: pass it once, beside \`operations\`. Nothing was written.`,
    )
  }
  try {
    tool.check(args)
  } catch (cause) {
    const { message } = reportFailure(tool.name, cause, id)
    throw new ToolError(`Operation "${id}": ${message}. Nothing was written.`)
  }
}

/** The operations of a batch, each a call its tool takes, or a refusal of all of it. */
function readOperations(
  asked: z.output<ReturnType<typeof operationsArg>>,
  tools: readonly Tool[],
): NoteOperation[] {
  if (JSON.stringify(asked).length > MAX_CHARACTERS) {
    throw new ToolError(
      `The operations hold more than ${MAX_CHARACTERS} characters. Nothing was written: send them in smaller batches.`,
      'LIMIT',
    )
  }
  const byName = new Map(tools.map((tool) => [tool.name, tool]))
  const operations = asked.flatMap(({ op, id, ...args }, index) => {
    const tool = byName.get(op)
    return tool === undefined ? [] : [{ id: id ?? String(index + 1), tool, args }]
  })
  for (const operation of operations) {
    checkOperation(operation)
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
  caller: ToolCaller,
  ownWrites: OwnWrites,
  { key, isDryRun }: { readonly key: string; readonly isDryRun: boolean },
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

  for (const [index, operation] of operations.entries()) {
    const { id, tool, args } = operation
    if (brokenBy !== undefined) {
      results.push({ id, outcome: 'skipped', after: brokenBy })
      continue
    }
    const trace = caller.trace.operation(index + 1)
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
      const writer = { ...caller, ownWrites, trace }
      const terms = { key: { key, part: id }, isDryRun }
      const answer = await runWrite(store, tool, args, writer, terms)
      trace.end(tool.name, outcomeOf(answer))
      results.push({ id, ...answer })
      if (answer.outcome === 'preview') {
        // Its notes are not as it would leave them, so one that follows can't be tried.
        stop([...namesIn(args), ...answer.writes.map(({ path }) => path)], id)
      }
    } catch (cause) {
      const { message, code, details } = reportFailure(tool.name, cause, trace.id)
      trace.end(tool.name, code)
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
export function batchTool(tools: readonly Tool[]): Tool {
  return cloudTool({
    name: 'apply_note_operations',
    description: `Several note writes in one call, in order, instead of a call per note: up to ${MAX_OPERATIONS}, and ${MAX_CHARACTERS} characters. Each goes in on its own; after one that fails, the later ones on the same note are skipped. Of the outcomes only \`applied\` has changed anything, and \`unknown\` may have. After an error or a lost answer send the same batch with the same key. A dry run tries only the first operation on each note.`,
    input: {
      operations: operationsArg(tools).describe(
        '`op`, the arguments of that tool (not idempotency_key or dry_run), and an `id` if you like. expected_revision: as read before the batch',
      ),
      idempotency_key: keyArg(MAX_KEY).describe('A key you make up for this batch'),
      dry_run: optional(z.boolean()),
      why: whyArg,
    },
    writes: true,
    run: async (store, args, caller) => {
      const { idempotency_key: key, dry_run: isDryRun = false, why } = args
      const operations = readOperations(args.operations, tools).map((operation) => ({
        ...operation,
        args: { why, ...operation.args },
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
      const terms = { key, isDryRun }
      return { results: await runInOrder(store, operations, caller, ownWrites, terms) }
    },
  })
}

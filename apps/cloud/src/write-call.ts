import { TaskToolError } from '@kore/core/tasks/task-vault'
import { type Caller, cleanWhy } from './caller'
import {
  ALLOWANCE_SPENT,
  describeFailure,
  isAllowanceSpent,
  isDatabaseError,
  isUndone,
} from './d1-errors'
import { type Operation, type Preview, newOperation, receiptOwner } from './operations'
import type { Receipt, ReceiptName, Receipts } from './receipts'
import type { NoteStore } from './store'
import type { Args } from './tool'
import { ToolError } from './tool-error'

/** The answer of a write call: what became of it, and beside that the tool's own fields. */
export interface WriteAnswer {
  /** `applied`, `unchanged` when the note already was as asked, or `preview` for a dry run. */
  readonly outcome?: unknown
  /** The note written, and its revision before and after; a dry run has none. */
  readonly path?: string
  readonly previous_revision?: number
  readonly revision?: number
  readonly [field: string]: unknown
}

/** What a write answers: the tool's own fields, then what became of the write. */
export function writeAnswer(receipt: Receipt, replayed: boolean): WriteAnswer {
  return {
    // A write that found nothing to change says so in its result.
    outcome: 'applied',
    ...receipt.result,
    path: receipt.path,
    operation_id: receipt.id,
    previous_revision: receipt.previousRevision,
    revision: receipt.revision,
    ...(replayed ? { replayed } : {}),
  }
}

/** What a dry run answers: the tool's own fields, then the notes it would write. */
function previewAnswer({ result, writes }: Preview): WriteAnswer {
  return { ...result, outcome: 'preview', writes }
}

/** The answer to a call whose key left `receipt` before: the same one, or a refusal when it asks for something else. */
function replay(receipt: Receipt, operation: Operation): WriteAnswer {
  if (receipt.request !== operation.request) {
    throw new ToolError(
      `This idempotency_key was already used for another ${receipt.tool} call. Nothing was written: use a new key for a new change.`,
      'IDEMPOTENCY_CONFLICT',
      { operation_id: receipt.id, path: receipt.path },
    )
  }
  return writeAnswer(receipt, receipt.id !== operation.id)
}

/** What to tell when a call broke and certainly wrote nothing. */
function nothingWritten(cause: unknown, operation: Operation): ToolError {
  const details = { operation_id: operation.id }
  if (isAllowanceSpent(cause)) {
    return new ToolError(`${ALLOWANCE_SPENT} Nothing was written.`, 'ALLOWANCE', details)
  }
  return isDatabaseError(cause)
    ? new ToolError(
        'Kore Cloud could not write just now. Nothing was written: make the same call again.',
        'TEMPORARY',
        details,
      )
    : new ToolError(
        'Kore Cloud broke on this call. Nothing was written, and the same call would likely break again.',
        'INTERNAL',
        details,
      )
}

/** What to tell when a call may have written, now or under the same key before. */
function outcomeUnknown({ id, key }: Operation): ToolError {
  return key === null
    ? new ToolError(
        `Kore Cloud lost its database while writing, so it can't tell whether this went in. Ask get_operation_status for ${id} and read the note before you write it again.`,
        'OUTCOME_UNKNOWN',
        { operation_id: id },
      )
    : new ToolError(
        "Kore Cloud lost its database, so it can't tell whether this went in. Make the same call again with the same idempotency_key: it is written only once.",
        'OUTCOME_UNKNOWN',
        { operation_id: id, idempotency_key: key },
      )
}

function logFailure({ id, tool }: Operation, cause: unknown): void {
  console.error('mcp: write failed', { operation: id, tool, cause: describeFailure(cause) })
}

/** The answer of a call that threw `cause`: that of the write that did go in, or why none did. */
async function settle(
  receipts: Receipts,
  name: ReceiptName,
  operation: Operation,
  cause: unknown,
): Promise<WriteAnswer> {
  const isRefusal = cause instanceof TaskToolError
  if (isRefusal && operation.key === null) {
    throw cause
  }
  if (!isRefusal) {
    logFailure(operation, cause)
  }
  const receipt = await receipts.find(name).catch(() => {
    throw outcomeUnknown(operation)
  })
  // A twin of this call may have gone in first: its write is the answer, not the refusal it caused.
  if (receipt !== null) {
    return replay(receipt, operation)
  }
  if (isRefusal) {
    throw cause
  }
  throw operation.isSent && !isUndone(cause)
    ? outcomeUnknown(operation)
    : nothingWritten(cause, operation)
}

/**
 * Run one write tool so that its answer always says what became of the write.
 * A call repeated with the same `idempotency_key` gets the first call's
 * answer, and one that breaks after its write went in still answers with it.
 */
export async function runWrite(
  store: NoteStore,
  tool: string,
  args: Args,
  caller: Caller,
  run: (args: Args, writer: Caller) => Promise<unknown>,
): Promise<WriteAnswer> {
  const operation = await newOperation(tool, args)
  const { id, key } = operation
  const name = key === null ? { id } : { key }
  const receipts = store.receipts(receiptOwner(caller))
  if (key !== null) {
    const earlier = await receipts.find(name).catch((cause: unknown) => {
      logFailure(operation, cause)
      throw outcomeUnknown(operation)
    })
    if (earlier !== null) {
      return replay(earlier, operation)
    }
  }
  try {
    const { idempotency_key: _key, dry_run: _dryRun, ...rest } = args
    await run(rest, { ...caller, why: cleanWhy(args.why), operation })
    if (operation.preview !== null) {
      return previewAnswer(operation.preview)
    }
    if (operation.receipt === null) {
      throw new Error(`${tool} answered without a receipt`)
    }
    return writeAnswer(operation.receipt, false)
  } catch (cause) {
    return await settle(receipts, name, operation, cause)
  }
}

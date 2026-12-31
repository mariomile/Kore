import { ToolRefusal } from '@kore/core/agent-tools/tool-refusal'
import { type ToolCaller, cleanWhy } from './caller'
import {
  ALLOWANCE_SPENT,
  describeFailure,
  isAllowanceSpent,
  isDatabaseError,
  isUndone,
} from './d1-errors'
import { type Operation, type Preview, newOperation, receiptOwner } from './operations'
import type { Receipt, Receipts } from './receipts'
import type { NoteStore } from './store'
import type { Args, Tool } from './tool'
import { ToolError } from './tool-error'

/** The answer of a write that went in: the tool's own fields, then what became of the write. */
interface WrittenAnswer {
  readonly outcome: Receipt['outcome']
  /** The note written, and its revision before and after. */
  readonly path: string
  readonly operation_id: string
  readonly previous_revision: number
  readonly revision: number
  /** Set when the answer is that of an earlier call with the same key. */
  readonly replayed?: boolean
}

/** The answer of a dry run: the tool's own fields, then the notes it would write. */
interface PreviewAnswer extends Pick<Preview, 'writes'> {
  /** `unchanged` when the note already is as asked. */
  readonly outcome: 'preview' | 'unchanged'
}

/** What a write call answers. */
export type WriteAnswer = WrittenAnswer | PreviewAnswer

export function writeAnswer(receipt: Receipt, replayed: boolean): WrittenAnswer {
  return {
    ...receipt.result,
    outcome: receipt.outcome,
    path: receipt.path,
    operation_id: receipt.id,
    previous_revision: receipt.previousRevision,
    revision: receipt.revision,
    ...(replayed ? { replayed } : {}),
  }
}

/** What a dry run answers: the tool's own fields, then the notes it would write. */
function previewAnswer({ result, writes }: Preview): PreviewAnswer {
  return { ...result, outcome: writes.length === 0 ? 'unchanged' : 'preview', writes }
}

/** The answer to a call that left `receipt`, now or before under the same key; refused when it asks for something else. */
function answerTo(operation: Operation, receipt: Receipt): WrittenAnswer {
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
        { operation_id: id, idempotency_key: key.key },
      )
}

function logFailure({ id, tool, isSent }: Operation, cause: unknown): void {
  const stage = isSent ? 'commit' : 'before the commit'
  console.error('mcp: write failed', { id, tool, stage, cause: describeFailure(cause) })
}

/** The receipt of a call that threw `cause` when its write did go in; throws why when none did. */
async function settle(receipts: Receipts, operation: Operation, cause: unknown): Promise<Receipt> {
  const isRefusal = cause instanceof ToolRefusal
  if (isRefusal && operation.key === null) {
    throw cause
  }
  if (!isRefusal) {
    logFailure(operation, cause)
  }
  if (operation.key === null && !operation.isSent) {
    throw nothingWritten(cause, operation)
  }
  const receipt = await receipts.find(operation.key ?? { id: operation.id }).catch(() => {
    throw outcomeUnknown(operation)
  })
  // A twin of this call may have gone in first: its write is the answer, not the refusal it caused.
  if (receipt !== null) {
    return receipt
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
 * A call repeated with the same key gets the first call's answer, and one that
 * breaks after its write went in still answers with it.
 */
export async function runWrite(
  store: NoteStore,
  tool: Tool,
  args: Args,
  caller: ToolCaller,
  terms: Pick<Operation, 'key' | 'isDryRun'>,
): Promise<WriteAnswer> {
  const operation = await newOperation(tool.name, args, caller.trace.id, terms)
  const { key } = operation
  const receipts = store.receipts(receiptOwner(caller))
  let receipt: Receipt | null = null
  if (key !== null) {
    receipt = await receipts.find(key).catch((cause: unknown) => {
      logFailure(operation, cause)
      throw outcomeUnknown(operation)
    })
  }
  if (receipt === null) {
    try {
      await tool.run(store, args, { ...caller, why: cleanWhy(args.why), operation })
      if (operation.preview !== null) {
        return previewAnswer(operation.preview)
      }
      if (operation.receipt === null) {
        throw new Error(`${tool.name} answered without a receipt`)
      }
      receipt = operation.receipt
    } catch (cause) {
      receipt = await settle(receipts, operation, cause)
    }
  }
  const answer = answerTo(operation, receipt)
  caller.ownWrites?.add(receipt)
  return answer
}

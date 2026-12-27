import type { Caller } from './caller'
import { receiptOwner } from './operations'
import { RECEIPT_DAYS } from './receipts'
import type { NoteStore } from './store'
import { type Args, type Tool, READS, stringArg } from './tool'
import { type WriteAnswer, runWrite, writeAnswer } from './write-call'

/** What every write tool takes; see `receipts.ts`. */
const idempotencyKeySchema = {
  type: 'string',
  description: 'Your own key for this change: the same call with the same key is written once',
}

/** What every write tool takes to show what it would do; see `dry-run.ts`. */
const dryRunSchema = {
  type: 'boolean',
  description: 'true: answer with what this would write, writing nothing',
}

/** A write tool as it is offered: each call of it is one {@link runWrite}. */
export interface WriteTool extends Tool {
  run: (store: NoteStore, args: Args, caller: Caller) => Promise<WriteAnswer>
}

/** `tool`, which writes, made repeatable under a key of the client's and open to a dry run. */
export function asWriteTool(tool: Tool): WriteTool {
  return {
    ...tool,
    inputSchema: {
      ...tool.inputSchema,
      properties: Object.assign(
        { idempotency_key: idempotencyKeySchema, dry_run: dryRunSchema },
        tool.inputSchema.properties,
      ),
    },
    run: async (store, args, caller) =>
      await runWrite(
        store,
        tool.name,
        args,
        caller,
        async (rest, writer) => await tool.run(store, rest, writer),
      ),
  }
}

/** How many of the caller's last writes `get_operation_status` lists. */
const STATUS_WRITES = 10

/** Asks for the receipt of an earlier write. */
export const STATUS_TOOL: Tool = {
  name: 'get_operation_status',
  description: `What became of a write of yours, when its answer was an error or never came: pass its operation_id or the idempotency_key you gave it. \`applied\` comes with the first answer; \`not_found\` means no such write went in so far: repeat the call with the same idempotency_key, which never writes twice. The key of a batch lists the operations of it that went in. With neither, your last ${STATUS_WRITES} writes. Kept ${RECEIPT_DAYS} days.`,
  inputSchema: {
    type: 'object',
    properties: { operation_id: { type: 'string' }, idempotency_key: { type: 'string' } },
  },
  annotations: READS,
  run: async (store, args, caller) => {
    const receipts = store.receipts(receiptOwner(caller))
    const id = stringArg(args, 'operation_id')
    const key = stringArg(args, 'idempotency_key')
    const name = id !== undefined ? { id } : key !== undefined ? { key } : null
    if (name === null) {
      const writes = await receipts.latest(STATUS_WRITES)
      return {
        writes: writes.map(({ id: operation_id, tool, path, revision, at }) => ({
          operation_id,
          tool,
          path,
          revision,
          at,
        })),
      }
    }
    const receipt = await receipts.find(name)
    // A key may name a call, a batch, or both.
    const batch = key === undefined ? [] : await receipts.ofBatch(key)
    if (receipt === null && batch.length === 0) {
      return { outcome: 'not_found' }
    }
    return {
      ...(receipt === null
        ? {}
        : { ...writeAnswer(receipt, true), tool: receipt.tool, at: receipt.at }),
      ...(batch.length === 0
        ? {}
        : { results: batch.map(({ id, receipt: part }) => ({ id, ...writeAnswer(part, false) })) }),
    }
  },
}

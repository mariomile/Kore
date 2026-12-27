import type { ToolCaller } from './caller'
import { receiptOwner } from './operations'
import { RECEIPT_DAYS } from './receipts'
import type { NoteStore } from './store'
import { type Args, type Tool, READS, stringArg } from './tool'
import { type WriteAnswer, runWrite, writeAnswer } from './write-call'

/** What every write tool takes; see `receipts.ts`. */
const idempotencyKeySchema = {
  type: 'string',
  description: 'A key you make up: repeated with it, the call is written once',
}

/** What every write tool takes to show what it would do; see `dry-run.ts`. */
const dryRunSchema = {
  type: 'boolean',
  description: 'true: only show what it would write',
}

/** A write tool as it is offered: each call of it is one {@link runWrite}. */
export interface WriteTool extends Tool {
  run: (store: NoteStore, args: Args, caller: ToolCaller) => Promise<WriteAnswer>
}

/** `tool`, which writes, made repeatable under a key of the client's and open to a dry run. */
export function asWriteTool(tool: Tool): WriteTool {
  return {
    ...tool,
    inputSchema: {
      ...tool.inputSchema,
      properties: {
        idempotency_key: idempotencyKeySchema,
        dry_run: dryRunSchema,
        ...tool.inputSchema.properties,
      },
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
  description: `What became of a write whose answer was an error or never came, by its operation_id or idempotency_key. \`applied\` comes with the first answer; \`not_found\`: not in so far: repeat the call with its key, or without one read the note first. The key of a batch lists the operations that went in. With neither, your last ${STATUS_WRITES} writes. Kept ${RECEIPT_DAYS} days.`,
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

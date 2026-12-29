import { inputSchemaOf, readArguments } from '@kore/core/agent-tools/define-tool'
import { z } from 'zod'
import { receiptOwner } from './operations'
import { RECEIPT_DAYS } from './receipts'
import { type Tool, cloudTool, keyArg, optional } from './tool'
import { runWrite, writeAnswer } from './write-call'

/** What every write tool takes beside its own arguments, which it leaves as they came in. */
const writeArgs = z.looseObject({
  /** See `receipts.ts`. */
  idempotency_key: optional(keyArg(400).describe('A key you make up: one write per key')),
  /** See `dry-run.ts`; the instructions say what it does. */
  dry_run: optional(z.boolean()),
})

/** `tool`, which writes, made repeatable under a key of the client's and open to a dry run. */
export function asWriteTool(tool: Tool): Tool {
  return {
    ...tool,
    inputSchema: {
      ...tool.inputSchema,
      properties: { ...inputSchemaOf(writeArgs).properties, ...tool.inputSchema.properties },
    },
    run: async (store, args, caller) => {
      const {
        idempotency_key: key,
        dry_run: isDryRun = false,
        ...rest
      } = readArguments(tool.name, writeArgs, args)
      return await runWrite(store, tool, rest, caller, {
        key: key === undefined ? null : { key },
        isDryRun,
      })
    },
  }
}

/** How many of the caller's last writes `get_operation_status` lists. */
const STATUS_WRITES = 10

/** Asks for the receipt of an earlier write. */
export const STATUS_TOOL = cloudTool({
  name: 'get_operation_status',
  description: `What became of a write whose answer was an error or never came, by its operation_id or idempotency_key; with neither, your last ${STATUS_WRITES} writes. \`applied\` comes with the first answer. \`not_found\`: not in so far, so repeat the call with its key, or without one read the note first. A batch's key lists the operations that went in. Kept ${RECEIPT_DAYS} days.`,
  input: { operation_id: optional(z.string()), idempotency_key: optional(z.string()) },
  writes: false,
  run: async (store, { operation_id: id, idempotency_key: key }, caller) => {
    const receipts = store.receipts(receiptOwner(caller))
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
})

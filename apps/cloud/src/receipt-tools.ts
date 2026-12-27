import { receiptOwner } from './operations'
import { RECEIPT_DAYS } from './receipts'
import { type Tool, READS, stringArg } from './tool'
import { writeAnswer } from './write-call'

/** What every write tool takes; see `receipts.ts`. */
const idempotencyKeySchema = {
  type: 'string',
  description:
    'A key you make up for this one change, such as a UUID. After an error or a lost answer, repeat the same call with the same key: it is written once, and you get the first answer',
}

/** A write tool as it is offered: repeatable under a key of the client's. */
export function repeatable(tool: Tool): Tool {
  if (tool.annotations.readOnlyHint) {
    return tool
  }
  return {
    ...tool,
    inputSchema: {
      ...tool.inputSchema,
      properties: Object.assign(
        { idempotency_key: idempotencyKeySchema },
        tool.inputSchema.properties,
      ),
    },
  }
}

/** How many of the caller's last writes `get_operation_status` lists. */
const STATUS_WRITES = 10

/** Asks for the receipt of an earlier write. */
export const STATUS_TOOL: Tool = {
  name: 'get_operation_status',
  description: `What became of a write of yours, when its answer was an error or never came: pass its operation_id or the idempotency_key you gave it. \`applied\` comes with the first answer; \`not_found\` means no such write went in so far: repeat the call with the same idempotency_key, which never writes twice. With neither, your last ${STATUS_WRITES} writes. Kept ${RECEIPT_DAYS} days.`,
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
    return receipt === null
      ? { outcome: 'not_found' }
      : { ...writeAnswer(receipt, true), tool: receipt.tool, at: receipt.at }
  },
}

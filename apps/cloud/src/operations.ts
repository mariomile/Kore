import type { Caller } from './caller'
import { hex } from './hex'
import { type Receipt, operationIdPrefix } from './receipts'
import { digest } from './secrets'
import type { CommitResult, NoteStore, VaultCommit } from './store'
import { ToolError } from './tool-error'

/** One write call of an agent, from its arguments to the receipt it leaves (`receipts.ts`). */

const MAX_KEY = 200

/** One write call: who made it is on the {@link Caller}, what it did in its {@link Receipt}. */
export interface Operation {
  readonly id: string
  /** The client's own key for the call; null when it gave none. */
  readonly key: string | null
  readonly tool: string
  /** A hash of the arguments, which tells a repeated call from a different one. */
  readonly request: string
  /** Whether a write was handed to the database, which may do it even if its answer never comes. */
  isSent: boolean
  /** The receipt of what this call wrote, once it has. */
  receipt: Receipt | null
}

function operationId(): string {
  return `${operationIdPrefix(Date.now())}${hex(crypto.getRandomValues(new Uint8Array(6)))}`
}

/** `value` as JSON with every object's keys in order, so equal arguments read the same. */
function canonical(value: unknown): string {
  return JSON.stringify(value, (_, inner: unknown) =>
    inner !== null && typeof inner === 'object' && !Array.isArray(inner)
      ? Object.fromEntries(Object.entries(inner).sort(([left], [right]) => (left < right ? -1 : 1)))
      : inner,
  )
}

/** The operation one call of `tool` is. `why` may be worded anew on a retry, so it doesn't count. */
export async function newOperation(
  tool: string,
  args: Readonly<Record<string, unknown>>,
): Promise<Operation> {
  const { idempotency_key: key = null, why: _why, ...rest } = args
  if (key !== null && (typeof key !== 'string' || key.trim() === '' || key.length > MAX_KEY)) {
    throw new ToolError(`\`idempotency_key\` must be a string of 1 to ${MAX_KEY} characters`)
  }
  return {
    id: operationId(),
    key,
    tool,
    request: hex(await digest(`${tool} ${canonical(rest)}`)),
    isSent: false,
    receipt: null,
  }
}

/** Whom the receipts of `caller` belong to: its own connection, since two agents may go by one name. */
export function receiptOwner(caller: Caller): string {
  return caller.connection ?? caller.agent ?? ''
}

/**
 * Commit what a tool call writes together with its receipt: the write of
 * `path`, the tool's whole `result`. Without an operation (a connector's own
 * writes) it is a plain commit.
 */
export async function commitCall(
  store: NoteStore,
  caller: Caller,
  commit: VaultCommit,
  receipt: Pick<Receipt, 'path' | 'previousRevision'> & { readonly result: object },
): Promise<CommitResult | null> {
  const { operation } = caller
  if (operation === undefined) {
    return await store.commit(commit)
  }
  const { id, key, tool, request } = operation
  operation.isSent = true
  const done = await store.commit({
    ...commit,
    receipt: { ...receipt, id, key, tool, request, owner: receiptOwner(caller) },
  })
  if (done !== null) {
    operation.receipt = done.receipt
  }
  return done
}

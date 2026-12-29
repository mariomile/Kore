import type { Caller } from './caller'
import { type PlannedWrite, planCommit } from './dry-run'
import { hex } from './hex'
import { type ClientKey, type Receipt, operationIdPrefix } from './receipts'
import { digest } from './secrets'
import type { NoteStore, VaultCommit, WriteRequest } from './store'

/** One write call of an agent, from its arguments to the receipt it leaves (`receipts.ts`). */

/** One write call: who made it is on the {@link Caller}, what it did in its {@link Receipt}. */
export interface Operation {
  readonly id: string
  /** The client's own key for the call; null when it gave none. */
  readonly key: ClientKey | null
  readonly tool: string
  /** A hash of the arguments, which tells a repeated call from a different one. */
  readonly request: string
  /** Whether the client only asked what the call would write. */
  readonly isDryRun: boolean
  /** Whether the database may have done a write whose answer has not come. */
  isSent: boolean
  /** The receipt of what this call wrote, once it has. */
  receipt: Receipt | null
  /** What a dry run would have written, once it knows. */
  preview: Preview | null
}

/** What a dry run answers: the tool's result, and the notes behind it. */
export interface Preview {
  readonly result: object
  readonly writes: readonly PlannedWrite[]
}

/** The id of one call; a write keeps it in its receipt. */
export function operationId(): string {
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

/**
 * The operation one call of `tool` is, by the `id` it came in under. `args`
 * are as the client sent them. `why` may be worded anew on a retry, so it
 * doesn't count.
 */
export async function newOperation(
  tool: string,
  { why: _why, ...rest }: Readonly<Record<string, unknown>>,
  id: string,
  { key, isDryRun }: Pick<Operation, 'key' | 'isDryRun'>,
): Promise<Operation> {
  return {
    id,
    // A dry run leaves no receipt, so its key stays free for the real call.
    key: isDryRun ? null : key,
    tool,
    request: hex(await digest(`${tool} ${canonical(rest)}`)),
    isDryRun,
    isSent: false,
    receipt: null,
    preview: null,
  }
}

/** Whom the receipts of `caller` belong to: its own connection, since two agents may go by one name. */
export function receiptOwner(caller: Caller): string {
  return caller.connection ?? caller.agent ?? ''
}

/** What a receipt keeps of `writes` for the note at `path`: whether it changed, where it was, and the others. */
function whatChanged(
  writes: readonly WriteRequest[],
  path: string,
): Pick<Receipt, 'outcome' | 'movedFrom' | 'alsoWrote'> {
  const movedFrom = writes.find(({ movedTo }) => movedTo === path)?.path
  return {
    outcome: writes.length === 0 ? 'unchanged' : 'applied',
    ...(movedFrom === undefined ? {} : { movedFrom }),
    alsoWrote: writes
      .filter((write) => write.path !== path && write.source !== null && write.baseVersion > 0)
      // Each goes in only on top of the version it was made from, and makes the next one.
      .map((write) => ({ path: write.path, revision: write.baseVersion + 1 })),
  }
}

/**
 * Commit what a tool call writes together with its receipt: the write of
 * `path`, the tool's whole `result`. Without an operation (a connector's own
 * writes) it is a plain commit; on a dry run nothing is written, and the
 * operation gets the {@link Preview} instead.
 */
export async function commitCall(
  store: NoteStore,
  caller: Caller,
  commit: VaultCommit,
  receipt: Pick<Receipt, 'path' | 'previousRevision'> & { readonly result: object },
): Promise<boolean> {
  const { operation } = caller
  if (operation === undefined) {
    return (await store.commit(commit)) !== null
  }
  if (operation.isDryRun) {
    const writes = await planCommit(store, commit)
    operation.preview = writes === null ? null : { result: receipt.result, writes }
    return writes !== null
  }
  const { id, key, tool, request } = operation
  operation.isSent = true
  const done = await store.commit({
    ...commit,
    receipt: {
      ...receipt,
      ...whatChanged(commit.writes, receipt.path),
      id,
      key,
      tool,
      request,
      owner: receiptOwner(caller),
    },
  })
  if (done === null) {
    // A lost race is an answer: nothing went in.
    operation.isSent = false
    return false
  }
  operation.receipt = done.receipt
  return true
}

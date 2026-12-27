import { z } from 'zod'

/**
 * A receipt for every write an agent makes, stored in the same transaction as
 * the write. An answer can get lost on its way after the note has changed;
 * the receipt then says what happened, and a client that repeats its call
 * with the same `idempotency_key` gets the first answer, not a second write.
 */

/** How long a receipt is kept, and with it an idempotency key. */
export const RECEIPT_DAYS = 30

/** What one call wrote. */
export interface Receipt {
  readonly id: string
  readonly tool: string
  readonly request: string
  readonly path: string
  /** The note's revision before the write; 0 when it was not there. */
  readonly previousRevision: number
  readonly revision: number
  /** `unchanged` when the note already was as asked: the revision is then the one before. */
  readonly outcome: 'applied' | 'unchanged'
  /** Where the note was, when the write moved it to `path`. */
  readonly movedFrom?: string | undefined
  /** The other notes the call wrote, such as those with a link to the one it moved. */
  readonly alsoWrote: readonly { readonly path: string; readonly revision: number }[]
  /** The tool's answer. */
  readonly result: Readonly<Record<string, unknown>>
  readonly at: string
}

/** A receipt as a commit takes it: the revision is the one the commit makes. */
export type NewReceipt = Omit<Receipt, 'revision' | 'at' | 'result'> & {
  readonly result: object
  /** Whom it belongs to; see `receiptOwner`. */
  readonly owner: string
  readonly key: string | null
}

/** How a receipt is found again: by the call's id, or by the key its client gave. */
export type ReceiptName = { readonly id: string } | { readonly key: string }

const receiptRowSchema = z.object({
  id: z.string(),
  tool: z.string(),
  request: z.string(),
  path: z.string(),
  previous_revision: z.number(),
  revision: z.number(),
  result: z.string(),
  at: z.string(),
})
/** The stored answer, and beside it what a receipt has only for some writes. */
const answerSchema = z.object({
  result: z.record(z.string(), z.unknown()),
  outcome: z.enum(['applied', 'unchanged']),
  movedFrom: z.string().optional(),
  alsoWrote: z.array(z.object({ path: z.string(), revision: z.number() })),
})

/** The answer as Workers before 0.22 stored it: the tool's own fields alone. */
const olderAnswerSchema = z
  .record(z.string(), z.unknown())
  .transform((result) => ({ result, outcome: 'applied' as const, alsoWrote: [] }))

/** The receipt a stored row holds. */
export function toReceipt(value: unknown): Receipt {
  const { previous_revision: previousRevision, result, ...row } = receiptRowSchema.parse(value)
  const answer = z.union([answerSchema, olderAnswerSchema]).parse(JSON.parse(result))
  return { ...row, previousRevision, ...answer }
}

/** The start of the key of every operation in the batch called `key`. */
function batchPrefix(key: string): string {
  return `[${JSON.stringify(key)},`
}

/** The key of operation `id` in the batch called `key`: no two batches make the same one. */
export function batchKey(key: string, id: string): string {
  return `${batchPrefix(key)}${JSON.stringify(id)}]`
}

/** The start of every operation id made at `now`: ids sort by time, so old receipts are one range. */
export function operationIdPrefix(now: number): string {
  return `op_${now.toString(36).padStart(9, '0')}`
}

/** Stores `receipt` with the revision its note has by then; run it after the write. */
export function receiptStatement(
  database: D1Database,
  receipt: NewReceipt,
  now: string,
): D1PreparedStatement {
  const { result, outcome, movedFrom, alsoWrote } = receipt
  return database
    .prepare(
      `INSERT INTO operations(id, owner, key, tool, request, path, previous_revision, revision, result, at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, (SELECT version FROM notes WHERE path = ?6), ?8, ?9)
       RETURNING *`,
    )
    .bind(
      receipt.id,
      receipt.owner,
      receipt.key,
      receipt.tool,
      receipt.request,
      receipt.path,
      receipt.previousRevision,
      JSON.stringify({ result, outcome, movedFrom, alsoWrote }),
      now,
    )
}

/** Drops the receipts past their time. Rides each write that leaves one, so no cron is needed. */
export function expireStatement(database: D1Database, now: string): D1PreparedStatement {
  const oldest = operationIdPrefix(Date.parse(now) - RECEIPT_DAYS * 86_400_000)
  return database.prepare('DELETE FROM operations WHERE id < ?1').bind(oldest)
}

/**
 * Drops the receipts that name one of `paths` whose note is gone: a note that
 * became private takes what was written in it out of Kore Cloud. Reads every
 * receipt, a month of writes at most, and only for that rare change.
 */
export function purgeStatement(
  database: D1Database,
  paths: readonly string[],
): D1PreparedStatement {
  return database
    .prepare(
      `DELETE FROM operations WHERE EXISTS (
         SELECT 1 FROM json_each(?1) gone JOIN notes ON notes.path = gone.value AND notes.deleted = 1
         WHERE operations.path = gone.value OR instr(operations.result, json_quote(gone.value)) > 0
       )`,
    )
    .bind(JSON.stringify(paths))
}

/** The receipts of one caller's writes. */
export class Receipts {
  readonly #db: D1Database
  readonly #owner: string

  constructor(database: D1Database, owner: string) {
    this.#db = database
    this.#owner = owner
  }

  /** The receipt a call left, or null when it wrote nothing (or longer than {@link RECEIPT_DAYS} ago). */
  async find(name: ReceiptName): Promise<Receipt | null> {
    const [column, value] = 'id' in name ? ['id', name.id] : ['key', name.key]
    const row = await this.#db
      .prepare(`SELECT * FROM operations WHERE ${column} = ?1 AND owner = ?2`)
      .bind(value, this.#owner)
      .first()
    return row === null ? null : toReceipt(row)
  }

  /** What went in of the batch called `key`, by the ids its operations had there. */
  async ofBatch(key: string): Promise<{ id: string; receipt: Receipt }[]> {
    const prefix = batchPrefix(key)
    const { results } = await this.#db
      .prepare(
        `SELECT *, json_extract(key, '$[1]') AS part FROM operations
         WHERE owner = ?1 AND key > ?2 AND key < ?2 || char(1114111) ORDER BY id`,
      )
      .bind(this.#owner, prefix)
      .all<{ part: string }>()
    return results.map((row) => ({ id: row.part, receipt: toReceipt(row) }))
  }

  /** The last `limit` receipts, newest first. */
  async latest(limit: number): Promise<Receipt[]> {
    const { results } = await this.#db
      .prepare('SELECT * FROM operations WHERE owner = ?1 ORDER BY id DESC LIMIT ?2')
      .bind(this.#owner, limit)
      .all()
    return results.map(toReceipt)
  }
}

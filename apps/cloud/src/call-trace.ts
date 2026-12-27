import { z } from 'zod'

/** What every call and operation leaves for the numbers (see `call-stats.ts`). */
interface RunRecord {
  readonly tool: string
  /** `ok` for a read; a write's own outcome, or `replayed`; the code of a refusal or failure. */
  readonly outcome: string
  /** From its arrival to its answer. A Worker's clock stands still while it computes, so this is the time spent waiting on the database. */
  readonly ms: number
}

/** One tool call. */
export interface CallRecord extends RunRecord {
  readonly kind: 'call'
  /** Characters of the request and of the answer. */
  readonly asked: number
  readonly answered: number
}

/** One operation of a batch, whose text is counted with the batch. */
export interface OperationRecord extends RunRecord {
  readonly kind: 'operation'
}

const writeAnswerSchema = z.object({ outcome: z.string(), replayed: z.boolean().optional() })

/** How a call that gave `answer` ended: a write says so itself. */
export function outcomeOf(answer: unknown): string {
  const { data } = writeAnswerSchema.safeParse(answer)
  return data?.replayed === true ? 'replayed' : (data?.outcome ?? 'ok')
}

/** One call on its way from the endpoint to its answer. */
export class CallTrace {
  readonly #records: (CallRecord | OperationRecord)[]
  readonly #startedAt: number
  /** Characters of the request; null for an operation of a batch. */
  readonly #asked: number | null

  /** `id` names the call in its answer, in the receipt it leaves and in the logs; what it did is noted in `records`. */
  constructor(
    readonly id: string,
    records: (CallRecord | OperationRecord)[],
    startedAt: number,
    asked: number | null,
  ) {
    this.#records = records
    this.#startedAt = startedAt
    this.#asked = asked
  }

  /** The trace of operation `index` of this call, a batch. Ids sort as text, so its number has two digits. */
  operation(index: number): CallTrace {
    const id = `${this.id}.${String(index).padStart(2, '0')}`
    return new CallTrace(id, this.#records, Date.now(), null)
  }

  /** `tool` is done, with an answer of `answered` characters. */
  end(tool: string, outcome: string, answered = 0): void {
    const run = { tool, outcome, ms: Date.now() - this.#startedAt }
    this.#records.push(
      this.#asked === null
        ? { kind: 'operation', ...run }
        : { kind: 'call', ...run, asked: this.#asked, answered },
    )
  }
}

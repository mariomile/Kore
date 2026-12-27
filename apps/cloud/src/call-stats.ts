import { addDaysIso, formatIsoUtc } from '@kore/utils'
import { z } from 'zod'
import type { CallRecord, OperationRecord } from './call-trace'
import type { DeliveryRecord } from './deliveries'
import { isBreakdown } from './tool-error'

/**
 * How the tools are doing: per day, tool and outcome, how many calls there
 * were, how long they took and how much text went each way. A call is only
 * counted, so nothing here tells what one was about, who made it or when.
 */

/** How long the counts are kept. */
export const STATS_DAYS = 30

/** Times are counted in steps of 2^(1/4), so a percentile is within a tenth of the true one. */
const STEPS_PER_DOUBLING = 4

function stepOf(ms: number): number {
  return ms <= 1 ? 0 : Math.ceil(Math.log2(ms) * STEPS_PER_DOUBLING)
}

function timeOf(step: number): number {
  return step === 0 ? 1 : Math.round(2 ** ((step - 0.5) / STEPS_PER_DOUBLING))
}

/** A row as stored: how often one tool ended one way in one time step. */
const rowSchema = z.object({
  kind: z.enum(['call', 'operation', 'delivery']),
  tool: z.string(),
  outcome: z.string(),
  step: z.number(),
  calls: z.number(),
  asked: z.number(),
  answered: z.number(),
})
type StatsRow = z.infer<typeof rowSchema>

/** What is counted, each under its own kind. */
export type StatsRecord = CallRecord | OperationRecord | DeliveryRecord

/** `record` as one row; what its kind does not have is empty. */
function rowOf({ ms, ...record }: StatsRecord): StatsRow {
  return {
    tool: '',
    outcome: 'delivered',
    asked: 0,
    answered: 0,
    ...record,
    step: stepOf(ms),
    calls: 1,
  }
}

/** Times in milliseconds that half, 95% and 99% of the calls stayed within. */
interface Percentiles {
  readonly p50: number
  readonly p95: number
  readonly p99: number
}

interface OperationStats extends Percentiles {
  readonly tool: string
  readonly calls: number
  readonly outcomes: Readonly<Record<string, number>>
}

interface ToolStats extends OperationStats {
  /** Mean tokens of a request and of an answer, at four characters each. */
  readonly tokens_in: number
  readonly tokens_out: number
}

export interface StatsReport {
  readonly since: string
  readonly calls: number
  /** Calls, and operations of a batch, that Kore Cloud itself failed. */
  readonly breakdowns: number
  readonly tools: readonly ToolStats[]
  /** The operations of `apply_note_operations`, by the tool each one names. */
  readonly in_batches?: readonly OperationStats[]
  /** From an agent's write to a device taking the note, once per device, for the notes taken within a day. */
  readonly to_devices?: Percentiles & { readonly notes: number }
}

function sum(rows: readonly StatsRow[], of: 'calls' | 'asked' | 'answered'): number {
  return rows.reduce((total, row) => total + row[of], 0)
}

function percentiles(rows: readonly StatsRow[]): Percentiles {
  const bySpeed = rows.toSorted((left, right) => left.step - right.step)
  const total = sum(rows, 'calls')
  const within = (share: number): number => {
    let seen = 0
    for (const { step, calls } of bySpeed) {
      seen += calls
      if (seen >= total * share) {
        return timeOf(step)
      }
    }
    return 0
  }
  return { p50: within(0.5), p95: within(0.95), p99: within(0.99) }
}

/** `describe` of each tool's own rows, the most used tool first. */
function byTool<Stats extends OperationStats>(
  rows: readonly StatsRow[],
  describe: (tool: string, own: readonly StatsRow[]) => Stats,
): Stats[] {
  return [...Map.groupBy(rows, ({ tool }) => tool)]
    .map(([tool, own]) => describe(tool, own))
    .toSorted((left, right) => right.calls - left.calls)
}

function operationStats(tool: string, rows: readonly StatsRow[]): OperationStats {
  const outcomes: Record<string, number> = {}
  for (const { outcome, calls } of rows) {
    outcomes[outcome] = (outcomes[outcome] ?? 0) + calls
  }
  return { tool, calls: sum(rows, 'calls'), ...percentiles(rows), outcomes }
}

function toolStats(tool: string, rows: readonly StatsRow[]): ToolStats {
  const stats = operationStats(tool, rows)
  const mean = (characters: number): number => Math.round(characters / stats.calls / 4)
  return {
    ...stats,
    tokens_in: mean(sum(rows, 'asked')),
    tokens_out: mean(sum(rows, 'answered')),
  }
}

/** The day `days` before `now`. */
function dayBefore(now: Date, days: number): string {
  return addDaysIso(formatIsoUtc(now), -days)
}

/** The counts, in the vault's database. */
export class CallStats {
  readonly #db: D1Database

  constructor(database: D1Database) {
    this.#db = database
  }

  /** Count `records`, and drop the days past their time. Never fails: a call matters more than its number. */
  async add(records: readonly StatsRecord[], now: Date = new Date()): Promise<void> {
    if (records.length === 0) {
      return
    }
    try {
      await this.#db.batch([
        this.#db
          .prepare(
            `INSERT INTO call_stats(day, kind, tool, outcome, step, calls, asked, answered)
             SELECT ?1, value ->> 'kind', value ->> 'tool', value ->> 'outcome', value ->> 'step',
               count(*), sum(value ->> 'asked'), sum(value ->> 'answered')
             FROM json_each(?2) WHERE true GROUP BY 2, 3, 4, 5
             ON CONFLICT DO UPDATE SET calls = calls + excluded.calls,
               asked = asked + excluded.asked, answered = answered + excluded.answered`,
          )
          .bind(dayBefore(now, 0), JSON.stringify(records.map(rowOf))),
        this.#db.prepare('DELETE FROM call_stats WHERE day <= ?1').bind(dayBefore(now, STATS_DAYS)),
      ])
    } catch {
      console.warn('mcp: calls not counted', records.length)
    }
  }

  /** The numbers of the last `days` days, today included, the most used tool first. */
  async report(days: number, now: Date = new Date()): Promise<StatsReport> {
    const since = dayBefore(now, days - 1)
    const { results } = await this.#db
      .prepare(
        `SELECT kind, tool, outcome, step, sum(calls) AS calls, sum(asked) AS asked, sum(answered) AS answered
         FROM call_stats WHERE day >= ?1 GROUP BY kind, tool, outcome, step`,
      )
      .bind(since)
      .all()
    const rows = z.array(rowSchema).parse(results)
    const { call = [], operation = [], delivery = [] } = Object.groupBy(rows, ({ kind }) => kind)
    return {
      since,
      calls: sum(call, 'calls'),
      breakdowns: sum(
        rows.filter(({ outcome }) => isBreakdown(outcome)),
        'calls',
      ),
      tools: byTool(call, toolStats),
      ...(operation.length === 0 ? {} : { in_batches: byTool(operation, operationStats) }),
      ...(delivery.length === 0
        ? {}
        : { to_devices: { notes: sum(delivery, 'calls'), ...percentiles(delivery) } }),
    }
  }
}

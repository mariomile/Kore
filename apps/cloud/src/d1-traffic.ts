import type { FakeD1 } from './d1-fake'

/** The characters a Worker sent to D1 and read back from it. */
export interface Traffic {
  characters: number
}

function charactersIn(value: unknown): number {
  return typeof value === 'string'
    ? value.length
    : value !== null && typeof value === 'object'
      ? Object.values(value).reduce((sum: number, part) => sum + charactersIn(part), 0)
      : 0
}

/**
 * Meter every text that crosses between the Worker and a {@link FakeD1}. The
 * Worker pays CPU time for each of those characters, and Cloudflare's free
 * plan ends a request after 10 ms of it, so a tool whose traffic grows with a
 * log that never stops growing ends up killed.
 */
export function meterTraffic({ sqlite }: FakeD1): Traffic {
  const traffic: Traffic = { characters: 0 }
  const prepare = sqlite.prepare.bind(sqlite)
  sqlite.prepare = ((sql: string) => {
    const statement = prepare(sql)
    const { all, run } = statement
    statement.all = ((...params: unknown[]) => {
      const rows = all.apply(statement, params as never)
      traffic.characters += charactersIn(params) + charactersIn(rows)
      return rows
    }) as typeof all
    statement.run = ((...params: unknown[]) => {
      traffic.characters += charactersIn(params)
      return run.apply(statement, params as never)
    }) as typeof run
    return statement
  }) as typeof prepare
  return traffic
}

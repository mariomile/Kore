import { createValueStore } from '@/lib/value-store'

/**
 * Agent runs the person kept (agent ink): their marks and the "while you
 * were away" card stop showing on this device. Run ids are commit ids, so
 * the newest {@link LIMIT} are plenty (runs leave the ink window in a day
 * anyway). Best-effort: without storage, a relaunch shows the ink again.
 */

const STORAGE_KEY = 'kore.agentInk.kept'
const LIMIT = 300

function load(): ReadonlySet<string> {
  try {
    const stored: unknown = JSON.parse(localStorage.getItem(STORAGE_KEY) ?? '[]')
    return new Set(Array.isArray(stored) ? stored.filter((id) => typeof id === 'string') : [])
  } catch {
    return new Set()
  }
}

export const keptAgentRuns = createValueStore<ReadonlySet<string>>(load())

/** Keep these runs: no more ink for them here. */
export function keepAgentRuns(ids: readonly string[]): void {
  const next = [...keptAgentRuns.get(), ...ids].slice(-LIMIT)
  keptAgentRuns.set(new Set(next))
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(next))
  } catch {
    // Storage unavailable: kept for this session only.
  }
}

import { gitAgentWrites, gitAgentWritesClear, gitCommitPaths, type AgentWrite } from './commands'

/**
 * Agent attribution for the backup (Plan 33, A1). `kore mcp` journals every
 * note an agent writes; before the regular commit, each agent's notes are
 * committed on their own, authored by that agent and carrying a
 * {@link AGENT_TRAILER} trailer, so the activity log can tell who changed
 * what. The CLI's always-on host signs its own commits the same way.
 *
 * A note the owner also edited since the agent wrote it lands in the
 * agent's commit with both edits: the journal names files, not lines.
 */

/** Trailer naming the agent on its commits (`TRAILER` in `kore-note-policy`'s `agent_identity.rs`). */
export const AGENT_TRAILER = 'Kore-Agent'

/** Trailer with the reason the agent gave (`WHY_TRAILER` there). */
export const WHY_TRAILER = 'Kore-Why'

/** One agent's distinct paths written for one reason (or none). */
export interface AgentWriteGroup {
  readonly name: string
  readonly email: string
  readonly why: string | null
  readonly paths: string[]
}

/**
 * Each agent's distinct paths per reason, in the order they were first
 * written. The writer already resolved each agent's name and address
 * (`agent_identity.rs`), so this only groups. A path written for two reasons
 * lands in the first group: the commit holds the file, not the edit.
 */
export function groupAgentWrites(writes: readonly AgentWrite[]): AgentWriteGroup[] {
  const groups = new Map<string, AgentWriteGroup>()
  const taken = new Set<string>()
  for (const write of writes) {
    const why = write.why ?? null
    const key = JSON.stringify([write.email, why])
    const group = groups.get(key) ?? { name: write.agent, email: write.email, why, paths: [] }
    groups.set(key, group)
    if (!taken.has(`${write.email}\n${write.path}`)) {
      taken.add(`${write.email}\n${write.path}`)
      group.paths.push(write.path)
    }
  }
  return [...groups.values()].filter((group) => group.paths.length > 0)
}

/** The trailer lines closing an agent's commit. */
export function agentTrailers(name: string, why: string | null): string {
  return why === null
    ? `${AGENT_TRAILER}: ${name}`
    : `${AGENT_TRAILER}: ${name}\n${WHY_TRAILER}: ${why}`
}

/**
 * Commit the journaled agent writes, one commit per agent, then clear what
 * was read. Returns whether any commit was made. Never throws: attribution
 * must not stop the backup, and a journal left in place is retried on the
 * next cycle.
 */
export async function commitAgentWrites(generation: number): Promise<boolean> {
  let journal
  try {
    journal = await gitAgentWrites(generation)
  } catch {
    return false
  }
  if (journal.lines === 0) {
    return false
  }
  let committed = false
  try {
    for (const { name, email, why, paths } of groupAgentWrites(journal.writes)) {
      const outcome = await gitCommitPaths(
        paths,
        { name, email, trailer: agentTrailers(name, why) },
        'Update notes',
        generation,
      )
      committed ||= outcome.committed
    }
    await gitAgentWritesClear(journal.lines, generation)
  } catch {
    return committed
  }
  return committed
}

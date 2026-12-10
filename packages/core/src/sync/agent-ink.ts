import { gitActivity, groupSittings, type ActivityCommit, type ActivitySitting } from './activity'
import { WHY_TRAILER } from './agent-commits'

/**
 * Agent ink: what agents wrote lately, read back from the backup's signed
 * history (Plan 33, A1) so a person sees it where it landed. Each agent run
 * (a sitting) stays inked until the person keeps it or undoes it; the ones
 * since the owner last worked are summed up as "while you were away".
 * Nothing new is stored in the vault: the `Kore-Agent` trailer is the
 * provenance, the same one every client reads.
 */

/** How long an agent's run stays inked when nobody keeps it. */
export const AGENT_INK_WINDOW_MS = 24 * 60 * 60 * 1000
/** Commits read to find recent runs: a day of work fits comfortably. */
const ACTIVITY_LIMIT = 200

/** An inked agent run. */
export interface InkedSitting extends ActivitySitting {
  readonly author: Extract<ActivitySitting['author'], { kind: 'agent' }>
}

export interface AgentInk {
  /** Agent runs inside the window and not kept yet, newest first. */
  readonly sittings: readonly InkedSitting[]
  /** Of those, the runs since the owner last committed anything. */
  readonly away: readonly InkedSitting[]
  /** Each inked commit's run, for a line's blame to find. */
  readonly byCommit: ReadonlyMap<string, InkedSitting>
  /** The reason the agent gave for an inked commit (its `Kore-Why`), when it gave one. */
  readonly whyByCommit: ReadonlyMap<string, string>
  /** Notes an inked run touched (only these are worth a blame). */
  readonly paths: ReadonlySet<string>
}

function isInked(sitting: ActivitySitting): sitting is InkedSitting {
  return sitting.author.kind === 'agent'
}

/** {@link AgentInk} from the log's newest commits (newest first). */
export function agentInkFrom(
  commits: readonly ActivityCommit[],
  nowMs: number,
  kept: ReadonlySet<string>,
): AgentInk {
  const all = groupSittings(commits)
  const since = nowMs - AGENT_INK_WINDOW_MS
  const sittings = all.filter(
    (sitting): sitting is InkedSitting =>
      isInked(sitting) && sitting.endMs >= since && !kept.has(sitting.id),
  )
  const ownerLast = all.find((sitting) => sitting.author.kind === 'owner')?.endMs ?? 0
  const byCommit = new Map<string, InkedSitting>()
  const paths = new Set<string>()
  for (const sitting of sittings) {
    for (const commit of sitting.commits) byCommit.set(commit, sitting)
    for (const note of sitting.notes) paths.add(note.path)
  }
  const whyByCommit = new Map<string, string>()
  for (const { commit, trailers } of commits) {
    const why = trailers.find((trailer) => trailer.key === WHY_TRAILER)?.value.trim()
    if (byCommit.has(commit) && why !== undefined && why !== '') whyByCommit.set(commit, why)
  }
  return {
    sittings,
    away: sittings.filter((sitting) => sitting.startMs > ownerLast),
    byCommit,
    whyByCommit,
    paths,
  }
}

/** The log's newest commits, for {@link agentInkFrom}; a vault without a backup has none. */
export async function loadRecentActivity(generation: number): Promise<ActivityCommit[]> {
  try {
    return (await gitActivity(null, ACTIVITY_LIMIT, generation)).commits
  } catch {
    return []
  }
}

function count(n: number, noun: string): string {
  return `${n} ${noun}${n === 1 ? '' : 's'}`
}

/**
 * One sentence per agent for the runs in `sittings`: "Claude edited 3 notes
 * and added 1." Agents in the order they last worked.
 */
export function agentInkSummary(sittings: readonly InkedSitting[]): string[] {
  const agents = new Map<string, { added: Set<string>; edited: Set<string> }>()
  for (const sitting of sittings) {
    const entry = agents.get(sitting.author.name) ?? { added: new Set(), edited: new Set() }
    for (const note of sitting.notes) {
      if (note.kind === 'added') entry.added.add(note.path)
      else if (note.kind !== 'deleted') entry.edited.add(note.path)
    }
    agents.set(sitting.author.name, entry)
  }
  return [...agents].flatMap(([name, { added, edited }]) => {
    for (const path of added) edited.delete(path)
    const parts = [
      edited.size > 0 ? `edited ${count(edited.size, 'note')}` : null,
      added.size > 0 ? `added ${edited.size > 0 ? added.size : count(added.size, 'note')}` : null,
    ].filter((part) => part !== null)
    return parts.length === 0 ? [] : [`${name} ${parts.join(' and ')}.`]
  })
}

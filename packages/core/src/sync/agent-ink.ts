import {
  gitActivity,
  groupSittings,
  type ActivityCommit,
  type ActivitySitting,
  type SittingNote,
} from './activity'
import { WHY_TRAILER } from './agent-commits'

/**
 * Agent ink: what agents wrote lately, read back from the backup's signed
 * history (Plan 33, A1) so a person sees it where it landed. Each agent run
 * (a sitting) stays inked until the person keeps it or undoes it; the ones
 * since the owner last worked are summed up as "while you were away"
 * ({@link awayRuns}).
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
  /**
   * When the owner's newest commit ended (0 without one): the fallback for
   * "since you last worked" on a device that has not seen the owner write.
   */
  readonly ownerCommitMs: number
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

/** Each commit's `Kore-Why` reason, for the commits that gave one. */
function reasonsOf(commits: readonly ActivityCommit[]): Map<string, string> {
  const reasons = new Map<string, string>()
  for (const { commit, trailers } of commits) {
    const why = trailers.find((trailer) => trailer.key === WHY_TRAILER)?.value.trim()
    if (why !== undefined && why !== '') reasons.set(commit, why)
  }
  return reasons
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
  const ownerCommitMs = all.find((sitting) => sitting.author.kind === 'owner')?.endMs ?? 0
  const byCommit = new Map<string, InkedSitting>()
  const paths = new Set<string>()
  for (const sitting of sittings) {
    for (const commit of sitting.commits) byCommit.set(commit, sitting)
    for (const note of sitting.notes) paths.add(note.path)
  }
  const whyByCommit = new Map([...reasonsOf(commits)].filter(([commit]) => byCommit.has(commit)))
  return {
    sittings,
    ownerCommitMs,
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

/**
 * The inked runs that started after `sinceMs`, for "while you were away".
 * Notes under `bookkeeping` (the memory kit's own folder: its run log,
 * transit, agent memory) are left out of each run, and a run that touched
 * nothing else is left out of the card: it is in Activity, but it is not
 * news. Undo still takes back the whole run.
 */
export function awayRuns(
  sittings: readonly InkedSitting[],
  sinceMs: number,
  bookkeeping: string | null,
): InkedSitting[] {
  const prefix = bookkeeping === null ? null : `${bookkeeping.replace(/\/+$/, '')}/`
  return sittings.flatMap((sitting) => {
    if (sitting.startMs <= sinceMs) {
      return []
    }
    const notes =
      prefix === null
        ? sitting.notes
        : sitting.notes.filter((note) => !note.path.startsWith(prefix))
    return notes.length === 0 ? [] : [{ ...sitting, notes }]
  })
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

/** What one agent run did to the notes a page is about (Details' "Agents"). */
export interface AgentTouch {
  readonly agent: string
  /** When the run ended, epoch ms. */
  readonly endMs: number
  /** The notes it touched among those asked about, with their net change. */
  readonly notes: readonly SittingNote[]
  /** The reason it gave (`Kore-Why`) on the newest of those commits, when it gave one. */
  readonly why: string | null
}

/**
 * Agent runs since `sinceMs` that touched a note `matches` accepts (one note,
 * or every note under a folder), newest first. Read from the same commit log
 * as agent ink, but kept runs stay listed: this is the page's history of who
 * worked on it, not a review queue.
 */
export function agentTouches(
  commits: readonly ActivityCommit[],
  matches: (path: string) => boolean,
  sinceMs: number,
): AgentTouch[] {
  const whyOf = reasonsOf(commits)
  return groupSittings(commits).flatMap((sitting) => {
    if (sitting.author.kind !== 'agent' || sitting.endMs < sinceMs) {
      return []
    }
    const notes = sitting.notes.filter((note) => note.kind !== 'deleted' && matches(note.path))
    if (notes.length === 0) {
      return []
    }
    const why = notes.map((note) => whyOf.get(note.commit)).find((reason) => reason !== undefined)
    return [{ agent: sitting.author.name, endMs: sitting.endMs, notes, why: why ?? null }]
  })
}

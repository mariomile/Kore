import {
  episodeSlug,
  formatEpisodeNote,
  parseLearnedFact,
  withMdExtension,
} from '@kore/core/cyber-brain/episode'
import { collapseOneLine, formatCyberBrainTransit } from '@kore/core/cyber-brain/format'
import { noteFileStem } from '@kore/core/graph/paths'
import type { Caller } from './caller'
import { openSessionRuns } from './cyber-brain-runs'
import {
  agentSlug,
  clock,
  memoryGuard,
  requirePaths,
  runEntry,
  targetInVault,
  transitPath,
  transitWrite,
} from './cyber-brain-vault'
import { commitCall } from './operations'
import { guardSource } from './note-guard'
import type { NoteStore } from './store'
import { ToolError } from './tool-error'

/** Tries before giving up: another episode may take the name, or another write the transit file. */
const EPISODE_ATTEMPTS = 5

export interface CyberBrainEpisodeArgs {
  readonly title: string
  readonly summary: string
  /** `"<fact> -> <Folder/Note.md>"`, or a fact alone for `dream` to place. */
  readonly facts: readonly string[]
  /** What the session left undone, for whoever picks the work up. */
  readonly next: readonly string[]
  readonly touched: readonly string[]
  readonly started?: string
}

function isoSeconds(date: Date): string {
  return date.toISOString().replace(/\.\d{3}Z$/, 'Z')
}

/**
 * Write the session's episode (SPEC 4.6) like `brain.mjs episode` in an
 * `inbox` brain: one note, each fact queued in transit with the episode as
 * its source, and one run record listing every line, so undoing the episode
 * reverts all of it. It claims the runs the agent's note writes left since
 * its last episode (`runs:`), and starts where the first of them did.
 */
export async function writeCyberBrainEpisode(
  store: NoteStore,
  args: CyberBrainEpisodeArgs,
  caller: Caller,
): Promise<{ path: string; facts: number; next: number }> {
  const { system, episodes } = await requirePaths(store)
  const title = collapseOneLine(args.title)
  const summary = args.summary.trim()
  if (title === '' || summary === '') {
    throw new ToolError('`title` and `summary` are required')
  }
  const next = args.next.map(collapseOneLine).filter(Boolean)
  const facts = args.facts
    .map(parseLearnedFact)
    .filter((fact) => fact !== null)
    .map(({ text, home }) => ({ text, home: home === null ? null : targetInVault(home) }))
  const guard = await memoryGuard(store, system)
  guard(`${title} ${summary} ${next.join(' ')}`)
  for (const fact of facts) {
    guard(`${fact.text} ${fact.home ?? ''}`)
  }

  const now = clock()
  const agent = agentSlug(caller.agent)
  const given = args.started === undefined ? null : new Date(args.started)
  if (given !== null && Number.isNaN(given.getTime())) {
    throw new ToolError(`\`started\` "${args.started}" is not an ISO date-time`)
  }
  const open = await openSessionRuns(store, system, agent, now.iso)
  const runs = given === null ? open : open.filter((run) => run.at >= isoSeconds(given))
  const started = given !== null ? isoSeconds(given) : (runs[0]?.at ?? now.iso)
  const transit = transitPath(system, caller, now.today)
  const touched = new Set([
    ...args.touched.map(withMdExtension),
    ...facts.flatMap((fact) => (fact.home === null ? [] : [fact.home])),
    ...runs.flatMap((run) =>
      run.writes
        .map((write) => write.split(' | ')[0]!.trim())
        .filter((path) => path.endsWith('.md') && !path.startsWith(`${system}/`)),
    ),
  ])
  const base = `${episodes}/${now.today.slice(0, 4)}/${now.today.slice(5, 7)}/${now.today}-${started.slice(11, 16).replace(':', '')}-${episodeSlug(title)}`

  let ordinal = 1
  for (let attempt = 1; attempt <= EPISODE_ATTEMPTS; attempt += 1) {
    const path = ordinal === 1 ? `${base}.md` : `${base}-${ordinal}.md`
    const entries = facts.map((fact) =>
      formatCyberBrainTransit({
        kind: 'fact',
        text: fact.text,
        ...(fact.home === null ? {} : { target: fact.home }),
        source: `[[${noteFileStem(path)}]]`,
        since: now.today,
      }),
    )
    const note = formatEpisodeNote({
      title,
      summary,
      agent,
      started,
      ended: now.iso,
      facts,
      next,
      touched,
      runs: runs.map((run) => run.key),
    })
    guardSource(note)
    const run = runEntry(system, now, caller, {
      skill: 'episode',
      summary: `episode: ${title.slice(0, 100)} (${facts.length} fact${facts.length === 1 ? '' : 's'}, ${runs.length} run${runs.length === 1 ? '' : 's'}) -> ${path}`,
      extra: { episode: path },
      writes: [
        `${path} | (new file) | # ${title}`,
        ...entries.map((entry) => `${transit} | (none) | ${entry}`),
      ],
    })
    const queued =
      entries.length === 0 ? null : await transitWrite(store, transit, entries, now.today, caller)
    const episode = { path, facts: facts.length, next: next.length }
    const commit = {
      preconditions: [{ path, version: 0 }, ...(queued === null ? [] : [queued.precondition])],
      writes: [
        { path, source: note, baseVersion: 0, author: caller.agent },
        ...(queued?.write == null ? [] : [queued.write]),
      ],
      logs: [run],
    }
    const receipt = { path, previousRevision: 0, result: episode }
    const done = await commitCall(store, caller, commit, receipt)
    if (done) {
      return episode
    }
    // Another episode took the name in the same minute, or the transit file changed.
    if ((await store.get(path)) !== null) {
      ordinal += 1
    }
  }
  throw new ToolError(
    'Other writes kept getting in the way of this episode. Nothing was written: try again.',
    'CONTENDED',
  )
}

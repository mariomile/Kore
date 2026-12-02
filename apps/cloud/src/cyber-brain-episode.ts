import {
  collapseOneLine,
  formatCyberBrainRunRecord,
  formatCyberBrainTransit,
} from '@kore/core/cyber-brain/format'
import type { Caller } from './caller'
import { openSessionRuns } from './cyber-brain-runs'
import {
  WRITE_ATTEMPTS,
  agentSlug,
  appendRun,
  appendTransit,
  clock,
  memoryGuard,
  precheckRun,
  requirePaths,
  runWrite,
  transitPath,
  type GuardSource,
  type Refuse,
} from './cyber-brain-tools'
import type { NoteStore } from './store'

/** A file-name slug like the kit's `slugify` (accents dropped, at most 48 characters). */
function slugify(value: string): string {
  return (
    collapseOneLine(value)
      .normalize('NFKD')
      .replaceAll(/[\u{300}-\u{36F}]/gu, '')
      .toLowerCase()
      .replaceAll(/[^a-z0-9]+/g, '-')
      .replaceAll(/^-+|-+$/g, '')
      .slice(0, 48)
      .replace(/-+$/, '') || 'item'
  )
}

function yamlQuote(value: string): string {
  return `"${collapseOneLine(value)
    .replaceAll('\\', '\\\\')
    .replaceAll('"', String.raw`\"`)}"`
}

function noteName(path: string): string {
  return path.replace(/^.*\//, '').replace(/\.md$/, '')
}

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

/** One learned fact and the note it belongs in (`null`: `dream` finds it a home). */
interface LearnedFact {
  readonly text: string
  readonly home: string | null
}

function withMd(note: string): string {
  return note.endsWith('.md') ? note : `${note}.md`
}

/** `"fact -> Note.md"` into its parts; `-> ?` or no arrow leaves the note to `dream`. */
function parseLearned(raw: string): LearnedFact | null {
  const match = /^(.*?)\s*->\s*(.+)$/.exec(raw)
  const text = collapseOneLine(match === null ? raw : match[1]!)
  const target = match === null ? '?' : collapseOneLine(match[2]!)
  return text === '' ? null : { text, home: target === '?' ? null : withMd(target) }
}

function isoSeconds(date: Date): string {
  return date.toISOString().replace(/\.\d{3}Z$/, 'Z')
}

/** The episode note exactly as `brain.mjs episode` lays it out (SPEC 4.6). */
function formatEpisodeNote(input: {
  readonly title: string
  readonly summary: string
  readonly agent: string
  readonly started: string
  readonly ended: string
  readonly facts: readonly LearnedFact[]
  readonly next: readonly string[]
  readonly touched: ReadonlySet<string>
  /** Keys of the run records this episode claims (SPEC 4.6). */
  readonly runs: readonly string[]
}): string {
  const minutes = Math.max(
    0,
    Math.round((Date.parse(input.ended) - Date.parse(input.started)) / 60_000),
  )
  const touched = [...input.touched].sort()
  const lines = [
    '---',
    `description: ${input.title}. What ${input.agent} did in this session and what it learned.`,
    'type: episode',
    `agent: ${input.agent}`,
    `date: ${input.ended.slice(0, 10)}`,
    `started: ${input.started}`,
    `ended: ${input.ended}`,
    `duration_min: ${minutes}`,
    'by: user',
    ...(touched.length > 0
      ? ['touched:', ...touched.map((note) => `  - ${yamlQuote(`[[${noteName(note)}]]`)}`)]
      : []),
    ...(input.runs.length > 0
      ? ['runs:', ...input.runs.map((key) => `  - ${yamlQuote(key)}`)]
      : []),
    '---',
    `# ${input.title}`,
    '',
    input.summary,
    '',
  ]
  if (input.facts.length > 0) {
    lines.push(
      '## Learned',
      '',
      ...input.facts.map(
        (fact) =>
          `- ${fact.text}${fact.home === null ? '' : ` -> [[${noteName(fact.home)}]]`} (waiting for dream)`,
      ),
      '',
    )
  }
  if (input.next.length > 0) lines.push('## Next', '', ...input.next.map((item) => `- ${item}`), '')
  return lines.join('\n')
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
  guardSource: GuardSource,
  refuse: Refuse,
): Promise<{ path: string; facts: number; next: number; runLogged: boolean }> {
  const { system, episodes } = await requirePaths(store, refuse)
  const title = collapseOneLine(args.title)
  const summary = args.summary.trim()
  if (title === '' || summary === '') {
    refuse('`title` and `summary` are required')
  }
  const next = args.next.map(collapseOneLine).filter(Boolean)
  const facts = args.facts.map(parseLearned).filter((fact) => fact !== null)
  const guard = await memoryGuard(store, system, refuse)
  guard(`${title} ${summary} ${next.join(' ')}`)
  for (const fact of facts) guard(`${fact.text} ${fact.home ?? ''}`)

  const now = clock()
  const agent = agentSlug(caller.agent)
  const given = args.started === undefined ? null : new Date(args.started)
  if (given !== null && Number.isNaN(given.getTime())) {
    refuse(`\`started\` "${args.started}" is not an ISO date-time`)
  }
  const open = await openSessionRuns(store, system, agent, now.iso)
  const runs = given === null ? open : open.filter((run) => run.at >= isoSeconds(given))
  const started = given !== null ? isoSeconds(given) : (runs[0]?.at ?? now.iso)
  const transit = transitPath(system, caller, now.today)
  const touched = new Set([
    ...args.touched.map(withMd),
    ...facts.flatMap((fact) => (fact.home === null ? [] : [fact.home])),
    ...runs.flatMap((run) =>
      run.writes
        .map((write) => write.split(' | ')[0]!.trim())
        .filter((path) => path.endsWith('.md') && !path.startsWith(`${system}/`)),
    ),
  ])
  const base = `${episodes}/${now.today.slice(0, 4)}/${now.today.slice(5, 7)}/${now.today}-${started.slice(11, 16).replace(':', '')}-${slugify(title)}`

  // Another episode may take the name in the same minute: the next suffix wins.
  for (let attempt = 1; attempt <= WRITE_ATTEMPTS; attempt += 1) {
    const path = attempt === 1 ? `${base}.md` : `${base}-${attempt}.md`
    const entries = facts.map((fact) =>
      formatCyberBrainTransit({
        kind: 'fact',
        text: fact.text,
        ...(fact.home === null ? {} : { target: fact.home }),
        source: `[[${noteName(path)}]]`,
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
    const run = runWrite(
      system,
      now,
      formatCyberBrainRunRecord({
        iso: now.iso,
        agent,
        skill: 'episode',
        summary: `episode: ${title.slice(0, 100)} (${facts.length} fact${facts.length === 1 ? '' : 's'}, ${runs.length} run${runs.length === 1 ? '' : 's'}) -> ${path}`,
        extra: { episode: path },
        writes: [
          `${path} | (new file) | # ${title}`,
          ...entries.map((entry) => `${transit} | (none) | ${entry}`),
        ],
      }),
    )
    await precheckRun(store, run, guardSource)
    const outcome = await store.write({ path, source: note, baseVersion: 0, author: caller.agent })
    if (outcome.status !== 'ok') continue
    if (entries.length > 0) {
      await appendTransit(store, transit, entries, now.today, caller, guardSource, refuse)
    }
    const runLogged = await appendRun(store, run, caller, guardSource, refuse)
    return { path, facts: facts.length, next: next.length, runLogged }
  }
  refuse('Another episode with this title was written at the same minute. Try another title.')
}

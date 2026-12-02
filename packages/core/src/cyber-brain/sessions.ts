/**
 * Implicit sessions (cyber-brain SPEC 4.6.1): the working sessions no agent
 * wrote an episode for, put together from the run records every write
 * already leaves. Mirrors `implicitSessions` in `cyber-brain/scripts/core.mjs`
 * (v0.5) line for line: `sessions.test.ts` runs the kit's shared vectors, so
 * Kore shows the sessions `brain.mjs sessions` lists. Pure; nothing is written.
 */
import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'
import { clipText, collapseOneLine, parseRunRecords, type RunRecord } from './format'

/** Runs of one agent closer than this many minutes are one session. */
export const SESSION_GAP_MIN = 60
const SESSION_HEAD_MAX = 60
const SESSION_TITLE_MAX = 80
const SESSION_TITLE_PARTS = 3

/** The prefixes `remember` and `decision` give their own summaries. */
const KIT_SUMMARY_RE = /^(?:(?:stored|queued) [a-z]+|decision): (.*?)(?: -> .*)?$/

export interface ImplicitSessionInput {
  /** `runs/YYYY-MM.md` texts, oldest month first. */
  readonly runs: readonly string[]
  readonly episodes?: readonly { readonly path: string; readonly text: string }[] | undefined
  readonly gapMin?: number | undefined
}

export interface ImplicitSession {
  readonly agent: string
  /** ISO times of the first and last run. */
  readonly started: string
  readonly ended: string
  readonly title: string
  /** One line per run. */
  readonly summary: string
  /** Run keys, oldest first. */
  readonly runs: readonly string[]
  /** The runs' `write` lines (`path | before | after`), in order. */
  readonly writes: readonly string[]
}

interface Run extends RunRecord {
  readonly summary: string
}

function isoField(value: unknown): string | null {
  if (value instanceof Date) return value.toISOString().replace(/\.\d{3}Z$/, 'Z')
  return typeof value === 'string' ? value : null
}

function runs(texts: readonly string[]): Run[] {
  const seen = new Map<string, number>()
  return texts.flatMap((text) =>
    parseRunRecords(text, seen).map((run) => ({
      ...run,
      summary: collapseOneLine(run.fields['summary'] ?? ''),
    })),
  )
}

/**
 * A run's summary as a session title part: the text a kit summary records
 * (without its prefix and ` -> <note>`), else the text up to the first ": "
 * when that comes early (the text after it when that is only the run's skill
 * or agent), else the summary clipped.
 */
function runHead(run: Run): string {
  if (run.summary === '') return collapseOneLine(run.skill) || 'run'
  const kit = KIT_SUMMARY_RE.exec(run.summary)
  if (kit?.[1]) return clipText(kit[1], SESSION_HEAD_MAX)
  const colon = run.summary.indexOf(': ')
  if (colon <= 0 || colon > SESSION_HEAD_MAX) return clipText(run.summary, SESSION_HEAD_MAX)
  const before = run.summary.slice(0, colon).toLowerCase()
  // "dream: …" says nothing the agent's name doesn't: the rest is the head
  const generic = [run.skill, run.agent].some(
    (name) => name !== '' && before === name.toLowerCase(),
  )
  return generic
    ? clipText(run.summary.slice(colon + 2), SESSION_HEAD_MAX)
    : run.summary.slice(0, colon)
}

/** The sessions no episode covers, newest first. */
export function implicitSessions(input: ImplicitSessionInput): ImplicitSession[] {
  const gapMs =
    (input.gapMin !== undefined && input.gapMin > 0 ? input.gapMin : SESSION_GAP_MIN) * 60000
  const episodes = (input.episodes ?? [])
    .map(
      (episode) =>
        parseFrontmatter(splitFrontmatter(episode.text).raw).data as Record<string, unknown>,
    )
    .filter((data) => data['type'] === 'episode')
  const claimed = new Set(
    episodes.flatMap((data) => {
      const list = data['runs']
      return Array.isArray(list) ? list.map(String) : typeof list === 'string' ? [list] : []
    }),
  )
  const covered = (agent: string, iso: string): boolean =>
    episodes.some((data) => {
      const started = isoField(data['started'])
      const ended = isoField(data['ended'])
      return (
        data['agent'] === agent &&
        started !== null &&
        ended !== null &&
        started <= iso &&
        iso <= ended
      )
    })

  const left = runs(input.runs)
    .filter((run) => !['episode', 'undo'].includes(run.skill))
    .filter((run) => !claimed.has(run.key) && !covered(run.agent, run.at))
    .sort((a, b) => a.at.localeCompare(b.at))

  const open = new Map<string, { agent: string; started: string; ended: string; runs: Run[] }>()
  const groups: { agent: string; started: string; ended: string; runs: Run[] }[] = []
  for (const run of left) {
    const current = open.get(run.agent)
    if (current !== undefined && Date.parse(run.at) - Date.parse(current.ended) <= gapMs) {
      current.runs.push(run)
      current.ended = run.at
    } else {
      const group = { agent: run.agent, started: run.at, ended: run.at, runs: [run] }
      open.set(run.agent, group)
      groups.push(group)
    }
  }

  return groups
    .map((group) => {
      const heads = [...new Set(group.runs.map(runHead))]
      const title =
        heads.slice(0, SESSION_TITLE_PARTS).join(' · ') +
        (heads.length > SESSION_TITLE_PARTS ? ' · …' : '')
      return {
        agent: group.agent,
        started: group.started,
        ended: group.ended,
        title: clipText(title, SESSION_TITLE_MAX),
        summary: group.runs
          .map((run) => run.summary)
          .filter(Boolean)
          .join('\n'),
        runs: group.runs.map((run) => run.key),
        writes: group.runs.flatMap((run) => run.writes),
      }
    })
    .sort((a, b) => b.started.localeCompare(a.started) || a.agent.localeCompare(b.agent))
}

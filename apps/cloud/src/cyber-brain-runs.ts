/**
 * Every note write over Kore Cloud leaves a run record (cyber-brain SPEC
 * "Every write leaves a run record"), so a remote agent's work shows up in
 * Memory as a session even when the agent never calls `log_episode`, and the
 * agent's own episode claims those runs when it does.
 */
import { collapseOneLine, parseRunRecords, type RunRecord } from '@kore/core/cyber-brain/format'
import { SESSION_GAP_MIN } from '@kore/core/cyber-brain/sessions'
import type { Caller } from './caller'
import { clock, cyberBrainPaths, runEntry } from './cyber-brain-vault'
import type { LogEntry } from './log-entries'
import type { NoteStore } from './store'

const WRITE_SIDE_MAX = 160

/** ` | ` separates a write line's fields, so it never appears inside one. */
function side(text: string): string {
  return collapseOneLine(text).replaceAll(' | ', ' / ').slice(0, WRITE_SIDE_MAX)
}

/** The one line of `text`, when it is a single short line a write line can carry as is. */
function singleLine(text: string): string | null {
  const lines = text.split('\n').filter((line) => line.trim() !== '')
  const line = lines.length === 1 ? lines[0]!.trim() : null
  return line !== null && line.length <= WRITE_SIDE_MAX && !line.includes(' | ') ? line : null
}

function lineCount(text: string): number {
  return text.split('\n').filter((line) => line.trim() !== '').length
}

/**
 * The run's `write` line for one note write, `path | before | after`. Exact
 * lines where `brain.mjs undo` can put them back; a parenthesised placeholder
 * where it cannot, which undo skips instead of half-reverting.
 */
export type NoteWrite = { readonly path: string; readonly title: string } & (
  | { readonly kind: 'create' }
  | { readonly kind: 'append'; readonly markdown: string }
  | { readonly kind: 'edit'; readonly oldText: string; readonly newText: string }
  | { readonly kind: 'properties'; readonly keys: readonly string[] }
  | { readonly kind: 'move'; readonly from: string; readonly linkers: readonly string[] }
)

/** The Cloud tool that makes each kind of write, recorded as the run's skill. */
const TOOL: Record<NoteWrite['kind'], string> = {
  create: 'create_note',
  append: 'append_to_note',
  edit: 'edit_note',
  properties: 'set_properties',
  move: 'move_note',
}

export function noteWriteLine(write: NoteWrite): string {
  switch (write.kind) {
    case 'create':
      return `${write.path} | (new file) | # ${side(write.title)}`
    case 'append': {
      const line = singleLine(write.markdown)
      return `${write.path} | (none) | ${line ?? `(appended ${lineCount(write.markdown)} lines)`}`
    }
    case 'edit': {
      if (write.oldText === '') {
        return noteWriteLine({ ...write, kind: 'append', markdown: write.newText })
      }
      const before = singleLine(write.oldText)
      const after = singleLine(write.newText)
      return before !== null && after !== null
        ? `${write.path} | ${before} | ${after}`
        : `${write.path} | (edited) | (${lineCount(write.newText)} lines)`
    }
    case 'properties':
      return `${write.path} | (properties) | (${side(write.keys.join(', '))})`
    case 'move':
      return `${write.path} | (moved from ${write.from}) | # ${side(write.title)}`
  }
}

/**
 * Every `write` line of one tool call: the note's own, then, for a move, one
 * placeholder per note whose links it retargeted (undo skips placeholders).
 */
export function noteWriteLines(write: NoteWrite): string[] {
  const linkers =
    write.kind === 'move'
      ? write.linkers.map((path) => `${path} | (links to ${write.from}) | (links to ${write.path})`)
      : []
  return [noteWriteLine(write), ...linkers]
}

/**
 * The run record of one note write by a Cloud tool, to commit with it. Null
 * when the vault has no cyber-brain or the note is one of its own system files
 * (the memory tools log those themselves).
 */
export async function noteWriteEntry(
  store: NoteStore,
  write: NoteWrite,
  caller: Caller,
): Promise<LogEntry | null> {
  const paths = await cyberBrainPaths(store)
  if (paths === null || write.path.startsWith(`${paths.system}/`)) {
    return null
  }
  const now = clock()
  const tool = TOOL[write.kind]
  return runEntry(paths.system, now, caller, {
    skill: tool,
    summary: `${tool}: ${collapseOneLine(write.title) || write.path}`,
    writes: noteWriteLines(write),
  })
}

function previousMonth(month: string): string {
  const [year, number] = month.split('-').map(Number) as [number, number]
  return number === 1 ? `${year - 1}-12` : `${year}-${String(number - 1).padStart(2, '0')}`
}

/** How much of the run logs' end is read first: hours of work, and far from a whole busy month. */
const LOG_END_CHARACTERS = 64_000

/** The end of the run logs up to `month`: into the month before only when this one is read whole. */
async function readRunLogs(
  store: NoteStore,
  system: string,
  month: string,
  characters: number,
): Promise<{ runs: RunRecord[]; isWhole: boolean }> {
  const read = async (name: string) => await store.logTail(`${system}/runs/${name}.md`, characters)
  const current = await read(month)
  const before = current.isWhole ? await read(previousMonth(month)) : null
  const seen = new Map<string, number>()
  return {
    runs: [before?.text ?? '', current.text].flatMap((text) => parseRunRecords(text, seen)),
    isWhole: before?.isWhole === true,
  }
}

/** The runs of `agent`'s open session among `runs`, and whether an older run could still belong to it. */
function sessionIn(
  runs: readonly RunRecord[],
  agent: string,
  nowIso: string,
): { open: RunRecord[]; mayStartEarlier: boolean } {
  const mine = runs
    .filter((run) => run.agent === agent && run.at <= nowIso)
    .sort((a, b) => a.at.localeCompare(b.at))
  const lastEpisode = mine.findLastIndex((run) => run.skill === 'episode')
  const unclaimed = mine.slice(lastEpisode + 1).filter((run) => run.skill !== 'undo')
  const gapMs = SESSION_GAP_MIN * 60_000
  let start = Date.parse(nowIso)
  let first = unclaimed.length
  for (let index = unclaimed.length - 1; index >= 0; index -= 1) {
    const at = Date.parse(unclaimed[index]!.at)
    if (start - at > gapMs) break
    first = index
    start = at
  }
  const oldestRead = runs[0] === undefined ? start : Date.parse(runs[0].at)
  // The oldest run read may be the second of its name, so the session has to start after it.
  const endsHere = lastEpisode === -1 ? start - oldestRead > gapMs : oldestRead < start
  return { open: unclaimed.slice(first), mayStartEarlier: !endsHere }
}

/**
 * The runs of `agent`'s session still open at `nowIso`: after its last
 * episode, chained no more than SESSION_GAP_MIN apart, the last one within
 * SESSION_GAP_MIN of now. Oldest first; empty when no session is open. Reads
 * only as much of the logs' end as the session takes.
 */
export async function openSessionRuns(
  store: NoteStore,
  system: string,
  agent: string,
  nowIso: string,
): Promise<RunRecord[]> {
  for (let characters = LOG_END_CHARACTERS; ; characters *= 4) {
    const { runs, isWhole } = await readRunLogs(store, system, nowIso.slice(0, 7), characters)
    const { open, mayStartEarlier } = sessionIn(runs, agent, nowIso)
    if (isWhole || !mayStartEarlier) {
      return open
    }
  }
}

/**
 * Every note write over Kore Cloud leaves a run record (cyber-brain SPEC
 * "Every write leaves a run record"), so a remote agent's work shows up in
 * Memory as a session even when the agent never calls `log_episode`, and the
 * agent's own episode claims those runs when it does.
 */
import {
  collapseOneLine,
  formatCyberBrainRunRecord,
  parseRunRecords,
  type RunRecord,
} from '@kore/core/cyber-brain/format'
import { SESSION_GAP_MIN } from '@kore/core/cyber-brain/sessions'
import type { Caller } from './caller'
import {
  agentSlug,
  appendRun,
  clock,
  cyberBrainPaths,
  runWrite,
  type GuardSource,
  type Refuse,
} from './cyber-brain-tools'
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
 * Append the run record for one note write by a Cloud tool. Nothing when the
 * vault has no cyber-brain or the note is one of its own system files (the
 * memory tools log those themselves). Never throws: the note is already
 * written, and a missing run record must not fail it.
 */
export async function logNoteWrite(
  store: NoteStore,
  write: NoteWrite,
  caller: Caller,
  guardSource: GuardSource,
  refuse: Refuse,
): Promise<boolean> {
  try {
    const paths = await cyberBrainPaths(store)
    if (paths === null || write.path.startsWith(`${paths.system}/`)) {
      return false
    }
    const now = clock()
    const tool = TOOL[write.kind]
    const run = runWrite(
      paths.system,
      now,
      formatCyberBrainRunRecord({
        iso: now.iso,
        agent: agentSlug(caller.agent),
        skill: tool,
        summary: `${tool}: ${collapseOneLine(write.title) || write.path}`,
        writes: noteWriteLines(write),
      }),
    )
    return await appendRun(store, run, caller, guardSource, refuse)
  } catch {
    return false
  }
}

function previousMonth(month: string): string {
  const [year, number] = month.split('-').map(Number) as [number, number]
  return number === 1 ? `${year - 1}-12` : `${year}-${String(number - 1).padStart(2, '0')}`
}

/**
 * The runs of `agent`'s session still open at `nowIso`: after its last
 * episode, chained no more than SESSION_GAP_MIN apart, the last one within
 * SESSION_GAP_MIN of now. Oldest first; empty when no session is open.
 */
export async function openSessionRuns(
  store: NoteStore,
  system: string,
  agent: string,
  nowIso: string,
): Promise<RunRecord[]> {
  const month = nowIso.slice(0, 7)
  const seen = new Map<string, number>()
  const texts = await Promise.all(
    [previousMonth(month), month].map(
      async (name) => (await store.get(`${system}/runs/${name}.md`))?.source ?? '',
    ),
  )
  const mine = texts
    .flatMap((text) => parseRunRecords(text, seen))
    .filter((run) => run.agent === agent && run.at <= nowIso)
    .sort((a, b) => a.at.localeCompare(b.at))
  const lastEpisode = mine.findLastIndex((run) => run.skill === 'episode')
  const open = mine.slice(lastEpisode + 1).filter((run) => run.skill !== 'undo')
  const gapMs = SESSION_GAP_MIN * 60_000
  let end = Date.parse(nowIso)
  let first = open.length
  for (let index = open.length - 1; index >= 0; index -= 1) {
    const at = Date.parse(open[index]!.at)
    if (end - at > gapMs) break
    first = index
    end = at
  }
  return open.slice(first)
}

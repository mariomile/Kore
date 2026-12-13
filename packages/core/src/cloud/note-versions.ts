import { lineHunks } from '@kore/utils'
import type { CloudNoteHistory, DeviceKind, KoreCloudDevice } from './client'

/**
 * A note's versions as the Versions panel shows them (Mario, 2026-12-13):
 * its current text, then every earlier text Kore Cloud keeps, each with who
 * wrote it (this Mac, an iPhone, an agent), how much it changed and its text,
 * so any of them can be previewed against the one before it and restored.
 */

/** Who wrote a version, as the panel names it. */
export type VersionWriter =
  | { kind: 'agent'; name: string }
  | { kind: 'device'; name: string; device: DeviceKind; self: boolean }
  /** A text written before Kore Cloud recorded devices (Worker 0.8.6). */
  | { kind: 'unknown' }

/** What a version changed against the one before it. */
export type VersionChange = { added: number; removed: number } | 'created' | null

export interface NoteVersionEntry {
  /** Kore Cloud's id for a kept text; null for the current one. */
  id: number | null
  writer: VersionWriter
  /** When it was written (ISO); the current text's is when Kore Cloud stored it. */
  writtenAt: string
  source: string
  /** The reason its writer gave (an agent's why, a restore). */
  why: string | null
  /** Lines added and removed against the version before it; `created` for a note's first text. */
  change: VersionChange
}

/** This app, as Kore Cloud knows it (`KoreCloudAccess`). */
export interface VersionsSelf {
  role: 'owner' | 'device'
  deviceId: string | null
}

const DEVICE_NAMES: Record<DeviceKind, string> = { mac: 'Mac', iphone: 'iPhone', ipad: 'iPad' }

/**
 * Who wrote a text: an agent by its name; a paired device by its kind, or by
 * its own name when two devices share a kind; the owner's apps as the Mac.
 */
export function versionWriter(
  author: string | null,
  device: string | null | undefined,
  devices: readonly KoreCloudDevice[],
  self: VersionsSelf,
): VersionWriter {
  if (author !== null) {
    return { kind: 'agent', name: author }
  }
  if (device === null || device === undefined) {
    return { kind: 'unknown' }
  }
  if (device === 'owner' || device.startsWith('owner:')) {
    return { kind: 'device', name: 'Mac', device: 'mac', self: self.role === 'owner' }
  }
  const id = device.startsWith('device:') ? device.slice('device:'.length) : device
  const found = devices.find((entry) => entry.id === id)
  const kind: DeviceKind = found?.kind ?? 'iphone'
  const shared = devices.filter((entry) => entry.kind === kind).length > 1
  return {
    kind: 'device',
    name: shared && found !== undefined ? found.name : DEVICE_NAMES[kind],
    device: kind,
    self: self.role === 'device' && self.deviceId === id,
  }
}

/** "This Mac", "iPhone", "Claude", "Kore Cloud". */
export function versionWriterLabel(writer: VersionWriter): string {
  if (writer.kind === 'agent') {
    return writer.name
  }
  if (writer.kind === 'unknown') {
    return 'Kore Cloud'
  }
  return writer.self ? `This ${writer.name}` : writer.name
}

function lines(text: string): string[] {
  const split = text.split('\n')
  if (split.at(-1) === '') {
    split.pop()
  }
  return split
}

/** Lines added and removed turning `before` into `after`. */
export function countLineChanges(
  before: string,
  after: string,
): { added: number; removed: number } {
  let added = 0
  let removed = 0
  for (const hunk of lineHunks(lines(before), lines(after))) {
    added += hunk.lines.length
    removed += hunk.end - hunk.start
  }
  return { added, removed }
}

/**
 * The timeline, newest first: `current` (this disk's text, written as Kore
 * Cloud's live version says) and then the kept texts. A kept text equal to
 * the one after it is a resave that changed nothing, and is left out.
 */
export function noteVersionTimeline(options: {
  history: CloudNoteHistory
  current: string
  devices: readonly KoreCloudDevice[]
  self: VersionsSelf
  /** ISO now, for a current text Kore Cloud has not stored yet. */
  now: string
}): NoteVersionEntry[] {
  const { history, devices, self } = options
  const live = history.live
  const entries: NoteVersionEntry[] = [
    {
      id: null,
      writer:
        live === null
          ? versionWriter(
              null,
              self.role === 'owner' ? 'owner' : `device:${self.deviceId}`,
              devices,
              self,
            )
          : versionWriter(live.author, live.device, devices, self),
      writtenAt: live?.writtenAt ?? options.now,
      source: options.current,
      why: live?.why ?? null,
      change: null,
    },
  ]
  for (const kept of history.versions) {
    if (kept.source === undefined || kept.source === entries.at(-1)?.source) {
      continue
    }
    entries.push({
      id: kept.id,
      writer: versionWriter(kept.author, kept.device, devices, self),
      writtenAt: kept.writtenAt,
      source: kept.source,
      why: kept.why ?? null,
      change: null,
    })
  }
  const oldestVersion = history.versions.at(-1)?.version
  return entries.map((entry, index) => {
    const before = entries[index + 1]
    if (before !== undefined) {
      return { ...entry, change: countLineChanges(before.source, entry.source) }
    }
    const first = entry.id === null ? history.versions.length === 0 : oldestVersion === 1
    return { ...entry, change: first ? 'created' : null }
  })
}

/** The reason a restore gives Kore Cloud, so the text it replaces is kept. */
export function restoreReason(entry: NoteVersionEntry): string {
  return `Restored the version of ${entry.writtenAt}`
}

/** Block syntax at a line's start (lists, tasks, headings, quotes), kept outside the marks. */
const BLOCK_PREFIX = /^(?:\s*(?:[-*+]\s+(?:\[[ x]\]\s+)?|\d+[.)]\s+|#{1,6}\s+|>\s?))*/i
/** How many names a restored note tries before giving up. */
export const RESTORE_NAME_ATTEMPTS = 20

/**
 * Where a deleted note comes back on its `attempt`-th try: its own path,
 * then `Plan (restored).md`, `Plan (restored 2).md`… beside it, so a note
 * made since at that name is never written over.
 */
export function restoredNotePath(path: string, attempt: number): string {
  if (attempt === 0) {
    return path
  }
  const slash = path.lastIndexOf('/')
  const stem = path.slice(slash + 1).replace(/\.md$/i, '')
  const suffix = attempt === 1 ? ' (restored)' : ` (restored ${attempt})`
  return `${path.slice(0, slash + 1)}${stem}${suffix}.md`
}

const FENCE = /^\s*(?:```|~~~)/

/** The note's own `==` and `~~` stay plain text, so the diff's marks are the only ones drawn. */
function escapeMarks(text: string): string {
  return text.replaceAll('==', String.raw`\=\=`).replaceAll('~~', String.raw`\~\~`)
}

/** `text` inside `marker`, with its outer spaces kept outside (Markdown needs them there). */
function wrap(text: string, marker: '==' | '~~'): string {
  const match = /^(\s*)([\s\S]*?)(\s*)$/.exec(text)
  const [, lead = '', core = '', trail = ''] = match ?? []
  return core === '' ? text : `${lead}${marker}${core}${marker}${trail}`
}

function wrapLine(line: string, marker: '==' | '~~'): string {
  const prefix = BLOCK_PREFIX.exec(line)?.[0] ?? ''
  return prefix + wrap(escapeMarks(line.slice(prefix.length)), marker)
}

/** Removed lines, struck; blank ones leave nothing to show. */
function struck(removed: readonly string[]): string[] {
  return removed.filter((line) => line.trim() !== '').map((line) => wrapLine(line, '~~'))
}

/** An added line, marked (a blank one stays blank). */
function marked(line: string): string {
  return line.trim() === '' ? line : wrapLine(line, '==')
}

/** Most of a line that may change and still read as one edited line rather than a new one. */
const WORD_DIFF_MAX_CHANGED = 0.6

/** One edited line, word by word: removed words struck, added ones marked; null when most of it changed. */
function wordDiffLine(before: string, after: string): string | null {
  const prefix = BLOCK_PREFIX.exec(after)?.[0] ?? ''
  if ((BLOCK_PREFIX.exec(before)?.[0] ?? '') !== prefix) {
    return null
  }
  const oldWords = before.slice(prefix.length).split(/(\s+)/)
  const newWords = after.slice(prefix.length).split(/(\s+)/)
  const hunks = lineHunks(oldWords, newWords)
  const changed = hunks.reduce(
    (sum, hunk) => sum + Math.max(hunk.end - hunk.start, hunk.lines.length),
    0,
  )
  if (changed > Math.max(oldWords.length, newWords.length) * WORD_DIFF_MAX_CHANGED) {
    return null
  }
  let out = prefix
  let cursor = 0
  for (const hunk of hunks) {
    out += escapeMarks(oldWords.slice(cursor, hunk.start).join(''))
    const removed = oldWords.slice(hunk.start, hunk.end).join('')
    const added = hunk.lines.join('')
    if (removed.trim() !== '') {
      out +=
        wrap(escapeMarks(removed), '~~') + (added.trim() !== '' && !/\s$/.test(removed) ? ' ' : '')
    }
    out += added.trim() === '' ? added : wrap(escapeMarks(added), '==')
    cursor = hunk.end
  }
  return out + escapeMarks(oldWords.slice(cursor).join(''))
}

/**
 * `after` as Markdown with what changed since `before` drawn in it: added
 * words and lines as highlights (`==`), removed ones struck (`~~`), which the
 * version view colors as insertions and deletions. Lines inside code blocks
 * stay as they are (marks don't draw there): added ones plain, removed ones out.
 */
export function versionDiffMarkdown(before: string | null, after: string): string {
  if (before === null) {
    return after
  }
  const oldLines = lines(before)
  const newLines = lines(after)
  const out: string[] = []
  let fenced = false
  /** Lines of `after` shown as they are, tracking code fences on the way. */
  const emitSame = (same: readonly string[]) => {
    for (const line of same) {
      out.push(fenced ? line : escapeMarks(line))
      if (FENCE.test(line)) {
        fenced = !fenced
      }
    }
  }
  let cursor = 0
  for (const hunk of lineHunks(oldLines, newLines)) {
    emitSame(oldLines.slice(cursor, hunk.start))
    const removed = oldLines.slice(hunk.start, hunk.end)
    const added = hunk.lines
    if (
      fenced ||
      added.some((line) => FENCE.test(line)) ||
      removed.some((line) => FENCE.test(line))
    ) {
      emitSame(added)
    } else if (removed.length === added.length) {
      for (const [index, line] of added.entries()) {
        const old = removed[index] ?? ''
        const words = wordDiffLine(old, line)
        if (words === null) {
          out.push(...struck([old]), marked(line))
        } else {
          out.push(words)
        }
      }
    } else {
      out.push(...struck(removed), ...added.map(marked))
    }
    cursor = hunk.end
  }
  emitSame(oldLines.slice(cursor))
  return `${out.join('\n')}\n`
}

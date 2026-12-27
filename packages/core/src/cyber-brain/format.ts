/**
 * Pure cyber-brain format helpers, zero I/O and safe for both `@kore/core` and
 * the Cloudflare Worker in `@kore/cloud`. Mirrors `cyber-brain/scripts/core.mjs`
 * (v0.2): transit entries, exclusions, secret patterns, and run records.
 */

export const CYBER_BRAIN_TRANSIT_KINDS = [
  'fact',
  'loop',
  'decision',
  'block',
  'observation',
  'skill',
] as const

export type CyberBrainTransitKind = (typeof CYBER_BRAIN_TRANSIT_KINDS)[number]

/** Secret patterns refused before writing any cyber-brain memory line. */
export const CYBER_BRAIN_SECRET_PATTERNS: readonly (readonly [RegExp, string])[] = [
  [/\bsk-[\w-]{20,}/, 'API key (sk-)'],
  [/\bgh[pousr]_[A-Za-z0-9]{30,}/, 'GitHub token'],
  [/\bgithub_pat_\w{30,}/, 'GitHub token'],
  [/\bAKIA[0-9A-Z]{16}\b/, 'AWS access key'],
  [/-----BEGIN [A-Z ]*PRIVATE KEY-----/, 'private key'],
  [/\bxox[baprs]-[A-Za-z0-9-]{10,}/, 'Slack token'],
]

export interface MemoryExclusion {
  readonly topic: string
  readonly reason: string | null
  readonly since: string | null
}

export interface MemoryTransitEntry {
  readonly path: string
  readonly agent: string
  readonly kind: string
  readonly text: string
  readonly target: string
  readonly source: string | null
  readonly since: string | null
  readonly was: string | null
}

/** Collapse newlines and excess whitespace into one line. */
export function collapseOneLine(value: string): string {
  return value
    .replaceAll(/[\r\n]+/g, ' ')
    .replaceAll(/\s+/g, ' ')
    .trim()
}

/** Clip to `max` characters, ending in `…` when cut (the kit's `clip`). */
export function clipText(value: string, max: number): string {
  return value.length > max ? `${value.slice(0, max - 1).trimEnd()}…` : value
}

/** Return the matched secret label, or null when clean. */
export function findCyberBrainSecret(text: string): string | null {
  for (const [pattern, label] of CYBER_BRAIN_SECRET_PATTERNS) {
    if (pattern.test(text)) {
      return label
    }
  }
  return null
}

const EXCLUSION_META_RE = /^[-*]\s+(.+?)\s*\[([^\]]*)\]\s*$/

/** Parse `System/memory/exclusions.md` body into exclusion entries. */
export function parseMemoryExclusions(body: string): MemoryExclusion[] {
  const entries: MemoryExclusion[] = []
  for (const raw of body.split(/\r?\n/)) {
    const line = raw.trim()
    if (!/^[-*]\s+/.test(line)) continue
    const withMeta = EXCLUSION_META_RE.exec(line)
    if (withMeta !== null) {
      const meta: Record<string, string> = {}
      for (const part of withMeta[2]!.split(/;\s*/)) {
        const kv = /^([a-z_]+):\s*(.*)$/.exec(part.trim())
        if (kv !== null) meta[kv[1]!] = kv[2]!.trim()
      }
      const topic = collapseOneLine(withMeta[1]!)
      if (topic !== '') {
        entries.push({
          topic,
          reason: meta['reason'] || null,
          since: meta['since'] || null,
        })
      }
      continue
    }
    const topic = collapseOneLine(line.replace(/^[-*]\s+/, ''))
    if (topic !== '') {
      entries.push({ topic, reason: null, since: null })
    }
  }
  return entries
}

/** Return the first active exclusion matching `text`, or null. */
export function matchMemoryExclusion(
  text: string,
  exclusions: readonly MemoryExclusion[],
): MemoryExclusion | null {
  const haystack = collapseOneLine(text).toLowerCase()
  if (haystack === '') return null
  for (const exclusion of exclusions) {
    const needle = collapseOneLine(exclusion.topic).toLowerCase()
    if (needle.length >= 2 && haystack.includes(needle)) {
      return exclusion
    }
  }
  return null
}

/** Format one transit entry: `- [kind] text -> target [source: ...; since: YYYY-MM-DD; was: ...]`. */
export function formatCyberBrainTransit(input: {
  readonly kind: CyberBrainTransitKind
  readonly text: string
  readonly target?: string
  readonly source: string
  readonly since: string
  readonly replaces?: string
}): string {
  const target = collapseOneLine(input.target ?? '') || '?'
  const was = input.replaces ? `; was: ${collapseOneLine(input.replaces)}` : ''
  return `- [${input.kind}] ${collapseOneLine(input.text)} -> ${target} [source: ${collapseOneLine(input.source)}; since: ${input.since}${was}]`
}

/** The keys that close a fact or transit line, whole; what they say may hold links. */
const LINE_KEYS_RE = /^\[(source:(?:\[\[[^[\]]*\]\]|\[[^[\]]*\]|[^\]])*)\]\s*$/

/** Between two keys; a `;` in what one says is no end of it. */
const KEY_END_RE = /;\s*(?=[a-z_]+:)/

/** A key and what it says; the key is '' when the text is no `key: value`. */
export type LineKey = readonly [key: string, value: string]

function lineKey(text: string): LineKey {
  const [, key = '', value = ''] = /^([a-z_]+):\s*(.*)$/.exec(text.trim()) ?? []
  return [key, value.trim()]
}

/**
 * What a line says and the keys that close it, or null when none do. The keys
 * start at the last `[source:`: a pattern over the whole line would try each
 * bracket of it, and a line with many would take minutes.
 */
export function splitLineKeys(
  line: string,
): { readonly head: string; readonly keys: readonly LineKey[] } | null {
  const at = line.lastIndexOf('[source:')
  const keys = at < 0 ? undefined : LINE_KEYS_RE.exec(line.slice(at))?.[1]
  return keys === undefined
    ? null
    : { head: line.slice(0, at).trimEnd(), keys: keys.split(KEY_END_RE).map(lineKey) }
}

const TRANSIT_HEAD_RE = /^\s*-\s+\[([a-z]+)\]\s+(.+)\s->\s+(.+)$/

/** Parse all transit lines from one `System/memory/inbox/<agent>/YYYY-MM-DD.md` file. */
export function parseMemoryTransitFile(
  path: string,
  agent: string,
  body: string,
): MemoryTransitEntry[] {
  const entries: MemoryTransitEntry[] = []
  for (const line of body.split(/\r?\n/)) {
    const split = splitLineKeys(line)
    if (split === null) continue
    const match = TRANSIT_HEAD_RE.exec(split.head)
    if (match === null) continue
    const meta: Readonly<Record<string, string>> = Object.fromEntries(split.keys)
    entries.push({
      path,
      agent,
      kind: match[1]!,
      text: match[2]!.trim(),
      target: match[3]!.trim(),
      source: meta['source'] || null,
      since: meta['since'] || null,
      was: meta['was'] || null,
    })
  }
  return entries
}

/** Format one run-log block appended to `System/runs/YYYY-MM.md`. */
export function formatCyberBrainRunRecord(input: {
  readonly iso: string
  readonly agent: string
  readonly skill: string
  readonly by?: string
  readonly outcome?: 'ok' | 'failed' | 'refused'
  readonly summary: string
  /** One-line fields before the writes, such as `episode: <path>` (SPEC 4.5). */
  readonly extra?: Readonly<Record<string, string>>
  readonly writes: readonly string[]
}): string {
  const summary = collapseOneLine(input.summary).slice(0, 180)
  const lines = [
    `## ${input.iso} ${input.agent} ${input.skill}`,
    `- agent: ${input.agent}`,
    `- skill: ${input.skill}`,
    `- by: ${input.by ?? 'user'}`,
    `- outcome: ${input.outcome ?? 'ok'}`,
    `- summary: ${summary}`,
    ...Object.entries(input.extra ?? {}).map(
      ([key, value]) => `- ${key}: ${collapseOneLine(value)}`,
    ),
    ...input.writes.map((write) => `- write: ${write}`),
  ]
  return lines.join('\n')
}

/** One record of `<system>/runs/YYYY-MM.md`, as the kit's `parseRuns` reads it. */
export interface RunRecord {
  /** The heading, plus ` #n` for the n-th repeat of the same heading. */
  readonly key: string
  /** ISO time from the heading. */
  readonly at: string
  /** `agent:` and `skill:`, else the heading's words. */
  readonly agent: string
  readonly skill: string
  /** Every `- key: value` line but `write`. */
  readonly fields: Readonly<Record<string, string>>
  /** The `write` lines (`path | before | after`), as written. */
  readonly writes: readonly string[]
}

/**
 * Parse run records like the kit's `parseRuns`. Pass the same `seen` map
 * across a brain's run files, oldest first, to number repeated headings the
 * way the kit does across months.
 */
export function parseRunRecords(text: string, seen = new Map<string, number>()): RunRecord[] {
  return text
    .split(/^## (?=\d{4}-\d{2}-\d{2}T)/m)
    .slice(1)
    .map((part) => {
      const lines = part.split(/\r?\n/)
      const header = lines[0]!.trim()
      const repeat = (seen.get(header) ?? 0) + 1
      seen.set(header, repeat)
      const fields: Record<string, string> = {}
      const writes: string[] = []
      for (const line of lines.slice(1)) {
        const pair = /^- ([a-z]+):\s*(.*)$/.exec(line)
        if (pair === null) continue
        if (pair[1] === 'write') writes.push(pair[2]!)
        else fields[pair[1]!] = pair[2]!.trim()
      }
      const [at = '', headerAgent = '', headerSkill = ''] = header.split(/\s+/)
      return {
        key: repeat > 1 ? `${header} #${repeat}` : header,
        at,
        agent: fields['agent'] || headerAgent,
        skill: fields['skill'] || headerSkill,
        fields,
        writes,
      }
    })
}

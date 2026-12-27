/**
 * Fact lines (SPEC 4.1) and which of them tell of a topic (SPEC 4.10). Mirrors
 * `cyber-brain/scripts/core.mjs`; the vectors of `brief-vectors.json` hold both.
 */
import { compareText } from '@kore/utils'
import { type LineKey, splitLineKeys } from './format'
import type { MemoryNote } from './memory-notes'
import { foldText, foldWords, onTopic, type TopicWord } from './topic'

/** Fact keys in their required order. */
const FACT_KEYS = ['source', 'since', 'until', 'was', 'confidence']
const FACT_HEAD_RE = /^\s*[-*](?:\s+(.*))?$/
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/

/** A fact that opens with its day tells what happened then, not how things are. */
const EVENT_RE = /^[*_(]*\d{4}-\d{2}-\d{2}\b/

/** `Price: 4 euro` gives a value to `Price`. */
const KEYED_RE = /^([^:]{2,40}): \S/

/** More lines than this under one key are a list, not values that disagree. */
const MAX_VALUES = 3

/** One fact line true on a date. */
export interface Fact {
  readonly path: string
  readonly fact: string
  readonly source: string
  readonly since?: string
  /** What it replaced. */
  readonly was?: string
  readonly confidence?: string
  /** It tells of something that happened on a day, not of how things are. */
  readonly event?: true
  /** Its note gives this many values to the same `Key:`, and they disagree. */
  readonly oneOf?: number
}

/** A fact on a topic; `partial` when it holds some of the words, not all. */
export interface TopicFact extends Fact {
  readonly partial?: true
}

/** The keys of a well-formed bracketed fact line, or null (malformed lines are skipped). */
function parseMeta(keys: readonly LineKey[]): Readonly<Record<string, string>> | null {
  const meta: Record<string, string> = {}
  let last = -1
  for (const [key, value] of keys) {
    const order = FACT_KEYS.indexOf(key)
    if (order < 0 || order < last) {
      return null
    }
    meta[key] = value
    last = order
  }
  const dates = [meta['since'], meta['until']]
  return dates.some((date) => date && !DATE_RE.test(date)) ? null : meta
}

/** The fact lines of a note that are true on `at`, in their order. No other line of it counts. */
export function factsInNote({ path, text }: MemoryNote, at: string): Fact[] {
  const facts: Fact[] = []
  for (const written of text.split(/\r?\n/)) {
    const split = splitLineKeys(written)
    if (split === null) {
      continue
    }
    const match = FACT_HEAD_RE.exec(split.head)
    const meta = parseMeta(split.keys)
    if (match === null || meta === null) {
      continue
    }
    const { source = '', since, until, was, confidence } = meta
    if ((since && since > at) || (until && until <= at)) {
      continue
    }
    const fact = match[1] ?? ''
    facts.push({
      path,
      fact,
      source,
      ...(since ? { since } : {}),
      ...(was ? { was } : {}),
      ...(confidence ? { confidence } : {}),
      ...(EVENT_RE.test(fact) ? { event: true } : {}),
    })
  }
  return withValues(facts)
}

function keyOf({ event, fact }: Fact): string | null {
  const key = event === true ? undefined : KEYED_RE.exec(fact)?.[1]
  return key === undefined ? null : foldWords(key)
}

/** The facts of one note, each told how many values its key has when they differ. */
function withValues(facts: readonly Fact[]): Fact[] {
  const values = new Map<string, Set<string>>()
  for (const fact of facts) {
    const key = keyOf(fact)
    if (key !== null) {
      values.set(key, (values.get(key) ?? new Set()).add(foldWords(fact.fact)))
    }
  }
  return facts.map((fact) => {
    const count = values.get(keyOf(fact) ?? '')?.size ?? 1
    return count > 1 && count <= MAX_VALUES ? { ...fact, oneOf: count } : fact
  })
}

/** How things are before what happened, sure before unsure, the newest first; those of one note as it has them. */
function byWorth(left: Fact, right: Fact): number {
  return (
    Number(left.event === true) - Number(right.event === true) ||
    Number(left.confidence === 'low') - Number(right.confidence === 'low') ||
    compareText(right.since ?? '', left.since ?? '') ||
    compareText(left.path, right.path)
  )
}

/**
 * The facts of `notes` true on `at` that tell of `words`, the most useful
 * first, each once. The path of its note counts as what a fact says, but for
 * the `system` folder, which would be the topic of them all.
 */
export function factsOn(
  notes: readonly MemoryNote[],
  words: readonly TopicWord[],
  at: string,
  system: string,
): TopicFact[] {
  const facts = notes.flatMap((note) => factsInNote(note, at)).toSorted(byWorth)
  const placeOf = (path: string): string =>
    path.startsWith(`${system}/`) ? path.slice(system.length + 1) : path
  const textOf = ({ path, fact, was }: Fact): string => `${placeOf(path)} ${fact} ${was ?? ''}`
  const found = onTopic(facts, textOf, words, { half: true })
  const once = new Map<string, TopicFact>()
  for (const { item, isPartial } of found) {
    // `Status: paused` in two notes tells of two things.
    const subject = KEYED_RE.test(item.fact) ? item.path : ''
    const text = `${subject}\n${foldText(item.fact).replace(/[\s.;,!]+$/, '')}`
    if (!once.has(text)) {
      once.set(text, isPartial ? { ...item, partial: true } : item)
    }
  }
  return [...once.values()]
}

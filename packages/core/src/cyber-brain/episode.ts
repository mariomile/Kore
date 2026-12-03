/**
 * The episode note (SPEC 4.6) exactly as `brain.mjs episode` lays it out,
 * for writers that can't run the kit's script (the Kore Cloud Worker). Pure
 * and Worker-safe; `parseMemoryEpisode` (memory-view) reads it back, and
 * `episode.test.ts` holds the two to each other.
 */
import { noteFileStem } from '../graph/paths'
import { collapseOneLine } from './format'

/** One learned fact and the note it belongs in (`null`: `dream` finds it a home). */
export interface LearnedFact {
  readonly text: string
  readonly home: string | null
}

/** A file-name slug like the kit's `slugify` (accents dropped, at most 48 characters). */
export function episodeSlug(value: string): string {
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

/** `Note` or `Note.md` as a note path. */
export function withMdExtension(note: string): string {
  return note.endsWith('.md') ? note : `${note}.md`
}

/** `"fact -> Note.md"` into its parts; `-> ?` or no arrow leaves the note to `dream`. */
export function parseLearnedFact(raw: string): LearnedFact | null {
  const match = /^(.*?)\s*->\s*(.+)$/.exec(raw)
  const text = collapseOneLine(match === null ? raw : match[1]!)
  const target = match === null ? '?' : collapseOneLine(match[2]!)
  return text === '' ? null : { text, home: target === '?' ? null : withMdExtension(target) }
}

function yamlQuote(value: string): string {
  return `"${collapseOneLine(value)
    .replaceAll('\\', '\\\\')
    .replaceAll('"', String.raw`\"`)}"`
}

export interface EpisodeNoteInput {
  readonly title: string
  readonly summary: string
  readonly agent: string
  /** ISO date-times, to the second. */
  readonly started: string
  readonly ended: string
  /** Every fact waits for `dream`: an episode written without the kit places none. */
  readonly facts: readonly LearnedFact[]
  readonly next: readonly string[]
  readonly touched: ReadonlySet<string>
  /** Keys of the run records the episode claims (SPEC 4.6), when it claims any. */
  readonly runs?: readonly string[]
}

/** The episode note, front matter and body, in the kit's wiki-link style. */
export function formatEpisodeNote(input: EpisodeNoteInput): string {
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
      ? ['touched:', ...touched.map((note) => `  - ${yamlQuote(`[[${noteFileStem(note)}]]`)}`)]
      : []),
    ...(input.runs !== undefined && input.runs.length > 0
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
          `- ${fact.text}${fact.home === null ? '' : ` -> [[${noteFileStem(fact.home)}]]`} (waiting for dream)`,
      ),
      '',
    )
  }
  if (input.next.length > 0) lines.push('## Next', '', ...input.next.map((item) => `- ${item}`), '')
  return lines.join('\n')
}

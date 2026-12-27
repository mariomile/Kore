import { splitFrontmatter } from './frontmatter'
import { sectionEnd } from './heading-blocks'
import { foldKey } from './keys'
import { scanHeadings } from './note-scan'

/**
 * Parts of a note for a reader who pays per token: a page of lines, the
 * properties, the headings, or one section. The pages break where the `kore`
 * CLI's do (`apps/cli/src/budget.rs`), so an agent reads on the same way in both.
 */

/** Characters counted as one token, the usual rule of thumb for Markdown. */
const CHARACTERS_PER_TOKEN = 4

/** How many tokens `text` takes, more or less. */
export function tokensOf(text: string): number {
  return Math.ceil(text.length / CHARACTERS_PER_TOKEN)
}

/** Consecutive lines of a note, and where the first one is in it. */
export interface NoteLines {
  readonly text: string
  /** The 1-based line of the note `text` starts at. */
  readonly line: number
}

/** Some of a note's lines. */
export interface NotePage {
  readonly text: string
  /** The 1-based line of the note that the next page starts at, when there is more. */
  readonly nextLine: number | null
  /** Characters left out of a line too long for a page of its own; 0 when none. */
  readonly omitted: number
}

/**
 * The lines of `lines` from line `fromLine` of the note that fit in
 * `maxTokens`. A first line longer than that is cut, so that a page never is
 * too long, and the next page starts at the line after it.
 */
export function pageOf(lines: NoteLines, fromLine: number, maxTokens: number): NotePage {
  const start = Math.max(fromLine, lines.line)
  const rest = lines.text.split(/(?<=\n)/).slice(start - lines.line)
  const budget = maxTokens * CHARACTERS_PER_TOKEN
  let length = 0
  let fitting = 0
  for (const line of rest) {
    if (length + line.length > budget) {
      break
    }
    length += line.length
    fitting += 1
  }
  const [first] = rest
  const isCut = fitting === 0 && first !== undefined && budget > 0
  const read = isCut ? 1 : fitting
  return {
    text: isCut ? first.slice(0, budget) : rest.slice(0, fitting).join(''),
    nextLine: read < rest.length ? start + read : null,
    omitted: isCut ? first.length - budget : 0,
  }
}

/** The note's headings, one per line as `12 ## Name`, `12` the line it is on. */
export function outlineOf(source: string): string {
  return scanHeadings(source)
    .map(({ line, level, text }) => `${line} ${'#'.repeat(level)} ${text}`)
    .join('\n')
}

/** A section of a note. */
export interface NoteSection extends NoteLines {
  /** The lines of the other headings with its name. */
  readonly alsoAt: readonly number[]
}

/** The whole note as one section. */
export function wholeNote(source: string): NoteSection {
  return { text: source, line: 1, alsoAt: [] }
}

/** The section under the first heading called `name`, heading and subsections included; null without one. */
export function sectionOf(source: string, name: string): NoteSection | null {
  const headings = scanHeadings(source)
  const called = (wanted: string) =>
    headings.filter(({ text }) => foldKey(text) === foldKey(wanted))
  // `#1 priority` is a name; `## Steps` is one with the marks of its heading.
  const exact = called(name)
  const [first, ...others] = exact.length > 0 ? exact : called(name.replace(/^#+\s*/, ''))
  return first === undefined
    ? null
    : {
        text: source.slice(first.from, sectionEnd(headings, first, source.length)),
        line: first.line,
        alsoAt: others.map(({ line }) => line),
      }
}

/** The YAML of the note's frontmatter, without its fences; empty when it has none. */
export function propertiesOf(source: string): string {
  return splitFrontmatter(source).raw?.trim() ?? ''
}

/**
 * The name of the section of `source` where most of `words`, spelled as the
 * note has them, come in one line; null when that is over the first heading or
 * they are nowhere.
 */
export function sectionHolding(source: string, words: readonly string[]): string | null {
  const above = source.length - splitFrontmatter(source).body.length
  const first = source.slice(0, above).split('\n').length
  const best = source
    .slice(above)
    .split('\n')
    .map((line) => words.filter((word) => line.includes(word)).length)
    .reduce((top, count, index) => (count > top.count ? { count, line: first + index } : top), {
      count: 0,
      line: 0,
    })
  return scanHeadings(source).findLast(({ line }) => line <= best.line)?.text ?? null
}

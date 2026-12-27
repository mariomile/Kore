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
 * The name of the section of `source` that `passage`, a few of its words in a
 * row, is from: of the lines with a word that has `mark` before it, the one
 * with most of the others. Null when that is over the first heading, or no
 * line has one.
 */
export function sectionHolding(source: string, passage: string, mark: string): string | null {
  const words = [...new Set(passage.match(/[\p{L}\p{N}_]+/gu) ?? [])]
  const marked = new Set(
    passage
      .split(mark)
      .slice(1)
      .flatMap((rest) => /^[\p{L}\p{N}_]+/u.exec(rest)?.[0] ?? []),
  )
  if (marked.size === 0) {
    return null
  }
  const { bodyOffset } = splitFrontmatter(source)
  const first = source.slice(0, bodyOffset).split('\n').length - 1
  const pattern = new RegExp(
    String.raw`(?<![\p{L}\p{N}_])(?:${words.join('|')})(?![\p{L}\p{N}_])`,
    'gu',
  )
  const lines = source.split('\n')
  let best = { count: 0, line: 0 }
  for (const [index, line] of lines.entries()) {
    const held = new Set(index < first ? [] : line.match(pattern))
    if (held.size > best.count && [...held].some((word) => marked.has(word))) {
      best = { count: held.size, line: index + 1 }
    }
  }
  // An underline makes a heading of the line before it.
  const read = best.count === 0 ? '' : lines.slice(0, best.line + 1).join('\n')
  return scanHeadings(read).findLast(({ line }) => line <= best.line)?.text ?? null
}

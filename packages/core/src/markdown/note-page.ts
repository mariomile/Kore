import { splitFrontmatter } from './frontmatter'
import { sectionEnd } from './heading-blocks'
import { foldKey } from './keys'
import { scanHeadings } from './note-scan'

/**
 * Parts of a note for a reader who pays per token: a page of lines, the
 * properties, the headings, or one section. The pages match the `kore` CLI's
 * (`apps/cli/src/budget.rs`), so an agent reads on the same way in both.
 */

/** Characters counted as one token, the usual rule of thumb for Markdown. */
const CHARACTERS_PER_TOKEN = 4

/** Some of a note's lines. */
export interface NotePage {
  readonly text: string
  /** The 1-based line of the note that the next page starts at, when there is more. */
  readonly nextLine: number | null
}

/** Consecutive lines of a note, and where the first one is in it. */
export interface NoteLines {
  readonly text: string
  /** The 1-based line of the note `text` starts at. */
  readonly line: number
}

/** The lines of `lines` from line `fromLine` of the note that fit in `maxTokens`; at least one. */
export function pageOf(lines: NoteLines, fromLine: number, maxTokens: number): NotePage {
  const all = lines.text.split(/(?<=\n)/)
  const first = Math.max(fromLine, lines.line) - lines.line
  const budget = maxTokens * CHARACTERS_PER_TOKEN
  let length = 0
  let end = first
  for (const line of all.slice(first)) {
    length += line.length
    if (end > first && length > budget) {
      break
    }
    end += 1
  }
  return {
    text: all.slice(first, end).join(''),
    nextLine: end < all.length ? lines.line + end : null,
  }
}

function lineAt(source: string, offset: number): number {
  return source.slice(0, offset).split('\n').length
}

/** The note's headings, one per line as `12 ## Name`, `12` the line it is on. */
export function outlineOf(source: string): string {
  return scanHeadings(source)
    .map(({ from, level, text }) => `${lineAt(source, from)} ${'#'.repeat(level)} ${text}`)
    .join('\n')
}

/** The section under the first heading called `name`, heading and subsections included; null without one. */
export function sectionOf(source: string, name: string): NoteLines | null {
  const headings = scanHeadings(source)
  const wanted = foldKey(name.replace(/^#+\s*/, ''))
  const heading = headings.find(({ text }) => foldKey(text) === wanted)
  return heading === undefined
    ? null
    : {
        text: source.slice(heading.from, sectionEnd(headings, heading, source.length)),
        line: lineAt(source, heading.from),
      }
}

/** The YAML of the note's frontmatter, without its fences; empty when it has none. */
export function propertiesOf(source: string): string {
  return splitFrontmatter(source).raw?.trim() ?? ''
}

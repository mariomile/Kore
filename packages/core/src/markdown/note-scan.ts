import { hiddenBlockIdTail, indentOf, scanLines } from './block-ids'
import { embedSnapshotText } from './embed-snapshot'
import { cleanHeadingText, collectTags, frontmatterTagNames, titleGiven } from './extract'
import { parseFrontmatter, splitFrontmatter } from './frontmatter'
import { foldTag } from './keys'
import type { Heading } from './model'
import { unescapeMarkdownText } from './plain-text'

/**
 * A note read line by line instead of through the grammar (`parseNote`), for
 * the one place that can't afford it: Kore Cloud, where Cloudflare ends a
 * request after 10 ms of work and a parse takes about 0.3 ms per 1,000
 * characters. It reads ordinary Markdown as the grammar does, some twenty
 * times faster; what it may miss is a heading or a `#tag` in an odd corner.
 */

/** A heading as a scan sees it. */
export type ScannedHeading = Pick<Heading, 'from' | 'level' | 'text'>

/** What opens a list item: the text under it starts where this ends. */
const LIST_MARK = /^(?!(?:[ \t]*\*){3,}[ \t]*$)[ \t]*(?:[-*+]|\d{1,9}[.)])(?:[ \t]|$)/

/** A rule, a heading's underline, or the row of dashes under a table's first. */
const RULE = /^[ \t]*(?:\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?|[*_=-]{3,})[ \t]*\r?$/

/** A line of a note's body, and what the lines before it make of it. */
interface BodyLine {
  readonly line: string
  /** Where it starts in the body. */
  readonly from: number
  /** Fenced, or indented as code. */
  readonly isCode: boolean
  /** Indented under a list item, whose block it is part of. */
  readonly isNested: boolean
}

function linesOf(body: string): BodyLine[] {
  const lines: BodyLine[] = []
  let from = 0
  /** The column of the text of the list the lines are in, if any. */
  let listText: number | null = null
  // Four spaces make code of a line, unless it goes on with a list or a paragraph.
  let mayIndent = true
  for (const { line, fenced } of scanLines(body.split('\n'))) {
    const isBlank = line.trim() === ''
    const isIndented = !isBlank && indentOf(line) >= 4
    const isNested: boolean = listText !== null && indentOf(line) >= listText
    const isCode: boolean = fenced || (isIndented && mayIndent && listText === null)
    lines.push({ line, from, isCode, isNested })
    if (!isBlank && !isIndented && !isNested) {
      listText = LIST_MARK.exec(line)?.[0].length ?? null
    }
    mayIndent = isBlank || isCode || ATX_HEADING.test(line) || RULE.test(line)
    from += line.length + 1
  }
  return lines
}

const ATX_HEADING = /^( {0,3})(#{1,6})(?:[ \t]|$)/
const UNDERLINE = /^ {0,3}(=+|-+)[ \t]*\r?$/
/** What opens a list item or a quote. */
const CONTAINER = /^(?!(?:[ \t]*\*){3,}[ \t]*$)[ \t]*(?:[-*+>]|\d{1,9}[.)])(?:[ \t]|$)/
/** A line that starts or goes on with no paragraph. */
const NOT_A_PARAGRAPH =
  /^(?:[ \t]*$|[ \t]*(?:[-*+>|]|\d+[.)])(?:[ \t]|$)| {4}|\t| {0,3}#{1,6}(?:[ \t]|$))/

/** The headings of `source` that open a section, in order. */
export function scanHeadings(source: string): ScannedHeading[] {
  const { body, bodyOffset } = splitFrontmatter(source)
  return headingsAmong(linesOf(body)).map((heading) => ({
    ...heading,
    from: bodyOffset + heading.from,
  }))
}

function headingsAmong(lines: readonly BodyLine[]): ScannedHeading[] {
  const headings: ScannedHeading[] = []
  /** Where the paragraph an underline would make a heading of starts. */
  let paragraph: BodyLine | undefined
  // Text right under a list item or a quote goes on with it.
  let isTaken = false
  for (const current of lines) {
    const { line, from, isCode, isNested } = current
    const [, indent = '', marks] = ATX_HEADING.exec(line) ?? []
    const underline = UNDERLINE.exec(line)?.[1]
    const isOutside = !isCode && !isNested
    if (isOutside && marks !== undefined) {
      headings.push({
        from: from + indent.length,
        level: marks.length,
        text: cleanHeadingText(line.slice(indent.length)),
      })
    } else if (isOutside && underline !== undefined && paragraph !== undefined) {
      headings.push({
        from: paragraph.from,
        level: underline.startsWith('=') ? 1 : 2,
        text: cleanHeadingText(paragraph.line),
      })
    } else if (isOutside && !isTaken && !NOT_A_PARAGRAPH.test(line)) {
      paragraph ??= current
      continue
    }
    isTaken = isNested || CONTAINER.test(line) || (isTaken && line.trim() !== '')
    paragraph = undefined
  }
  return headings
}

/** What opens a line without being its text: quote and list marks, a task's box, a heading's `#`. */
const LINE_MARKS =
  /^[ \t]*(?:>[ \t]?|(?:[-*+]|\d{1,9}[.)])(?:[ \t]+|$))*(?:\[[ x/<>?-]\][ \t]+)?(?:#{1,6}(?:[ \t]+|$))?/i
const COMMENT = /<!--(?:(?!<!--)[\s\S])*?-->/g
/** Code, which keeps every character; whichever of the four starts first holds the others. */
const CODE = /(?<!`)(?<ticks>`+)(?!`)(?<code>(?:(?!\n[ \t]*\n)[\s\S])+?)(?<!`)\k<ticks>(?!`)/
const LINK =
  /!?\[(?<label>[^[\]\n]*)\]\([^()\s]*(?:\([^()\s]*\)[^()\s]*)*(?<title>[ \t]+"[^"\n]*")?[ \t]*\)/
const URL_TEXT = /<?\bhttps?:\/\/[^\s<>|]+>?/
/** Where a link by reference leads (`[label]: https://…`). */
const REFERENCE = /(?<=^ {0,3}\[[^\]\n]+\]:)[ \t]*\S+/
const WIKI_LINK = /!?\[\[(?<wiki>[^[\]\n]*)\]\]/
const INLINE = new RegExp(
  [CODE, WIKI_LINK, LINK, REFERENCE, URL_TEXT].map(({ source }) => source).join('|'),
  'gm',
)
/** Marks of emphasis: a run of them, or one at the edge of a word. */
const EMPHASIS = /\*{2,}|~{2}|={2}|`+|(?<![\p{L}\p{N}\\])[*_]+|(?<!\\)[*_]+(?![\p{L}\p{N}])/gu

/** The named parts of an {@link INLINE} match; a bare URL has none. */
interface InlineParts {
  readonly code?: string
  readonly wiki?: string
  readonly label?: string
  readonly title?: string
}

/** A line of Markdown without the marks that say what block it is, or its hidden id. */
function lineText(line: string): string {
  if (RULE.test(line)) {
    return ''
  }
  const tail = line.includes('^') ? hiddenBlockIdTail(line) : null
  const text = (tail === null ? line : line.slice(0, tail.start)).replace(LINE_MARKS, '')
  return text.trimStart().startsWith('|') ? text.replaceAll('|', ' ') : text
}

/**
 * The words of `lines`, none of them code, as `parseNote` gives them to the
 * search index; the `#tags` among them go into `tags`.
 */
function readProse(lines: readonly string[], tags: Map<string, string>): string {
  const markdown = lines
    .map(lineText)
    .join('\n')
    .replaceAll(COMMENT, (comment) => embedSnapshotText(comment) ?? comment)
  // A `#` is no tag inside code, a wiki link or a URL.
  let mentions = ''
  let words = ''
  let end = 0
  for (const match of markdown.matchAll(INLINE)) {
    const { code, wiki, label, title = '' }: InlineParts = match.groups ?? {}
    const before = markdown.slice(end, match.index)
    mentions += `${before}.${label ?? ''}`
    words += `${before}${code ?? wiki?.replaceAll('|', ' ') ?? (label === undefined ? ' ' : label + title)}`
    end = match.index + match[0].length
  }
  collectTags(mentions + markdown.slice(end), [], tags)
  return unescapeMarkdownText((words + markdown.slice(end)).replaceAll(EMPHASIS, ''))
}

/** Consecutive lines that are all code, or all not. */
interface LineRun {
  readonly lines: string[]
  readonly isCode: boolean
}

function runsOf(lines: readonly BodyLine[]): LineRun[] {
  const runs: LineRun[] = []
  for (const { line, isCode } of lines) {
    const run = runs.at(-1)
    if (run?.isCode === isCode) {
      run.lines.push(line)
    } else {
      runs.push({ lines: [line], isCode })
    }
  }
  return runs
}

const FENCE_LINE = /^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*(?:`{3}|~{3})/

/** What {@link scanNote} reads: the parts of a note that search and lookups work on. */
export interface ScannedNote {
  readonly title: string
  readonly tags: string[]
  readonly text: string
}

/** Title, tags and text of the note at `path`, as `parseNote` has them. */
export function scanNote(path: string, source: string): ScannedNote {
  const { raw, body } = splitFrontmatter(source)
  const { data: frontmatter } = parseFrontmatter(raw)
  const lines = linesOf(body)
  const heading = headingsAmong(lines).find(({ level, text }) => level === 1 && text !== '')
  const tags = new Map<string, string>()
  for (const tag of frontmatterTagNames(frontmatter)) {
    if (!tags.has(foldTag(tag))) {
      tags.set(foldTag(tag), tag)
    }
  }
  const texts = runsOf(lines).map(({ lines: run, isCode }) => {
    return isCode ? run.filter((line) => !FENCE_LINE.test(line)).join('\n') : readProse(run, tags)
  })
  return {
    title: titleGiven(frontmatter, heading?.text ?? null, path),
    tags: [...tags.values()],
    text: texts.join(' ').replaceAll(/\s+/g, ' ').trim(),
  }
}

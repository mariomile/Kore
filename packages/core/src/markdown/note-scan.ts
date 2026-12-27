import { ATX_HEADING_RE, hiddenBlockIdTail, indentOf, scanLines } from './block-ids'
import { embedSnapshotText } from './embed-snapshot'
import {
  authoredTitleOfSource,
  cleanHeadingText,
  collectTags,
  declaredTags,
  titleGiven,
} from './extract'
import { parseFrontmatter, splitFrontmatter } from './frontmatter'
import type { Heading } from './model'
import { unescapeMarkdownText } from './plain-text'

/**
 * A note read line by line instead of through the grammar (`parseNote`), for
 * what Kore Cloud searches: Cloudflare ends a request after 10 ms of work, and
 * a parse takes about 0.3 ms per 1,000 characters. The apps send Kore Cloud
 * what this same scan reads (`noteWrite`), so a note is found by the same
 * words whoever wrote it.
 *
 * The title is always the grammar's. The rest is as the grammar has it in
 * ordinary Markdown, some ten times faster; inside HTML a heading or a `#tag`
 * may be read that the grammar leaves out.
 */

/** A heading that opens a section, as a scan sees it. */
export interface ScannedHeading extends Pick<Heading, 'from' | 'level' | 'text'> {
  /** The 1-based line it starts on. */
  readonly line: number
}

/** What opens a list item: the text under it starts where this ends. */
const LIST_MARK = /^(?!(?:[ \t]*\*){3,}[ \t]*$)[ \t]*(?:[-*+]|\d{1,9}[.)])(?:[ \t]|$)/

/** What opens a quote. */
const QUOTE_MARK = /^[ \t]*>/

/** A rule, a heading's underline, or the row of dashes under a table's first, on a trimmed line. */
const RULE = /^(?:\|?[ \t]*:?-+:?(?:[ \t]*\|[ \t]*:?-+:?)*[ \t]*\|?|[*_=-]{3,})$/

/** A block over several lines whose text is no Markdown. */
interface RawBlock {
  readonly opens: (text: string) => boolean
  /** Whether the text of a line, past what opens the block, ends it. */
  readonly closes: (text: string) => boolean
}

/** A formula, a remark, raw HTML. A formula's `$$` stand alone: `$$ · Italian` is a price. */
const RAW_BLOCKS: readonly RawBlock[] = [
  { opens: (text) => text === '$$', closes: (text) => text === '$$' },
  { opens: (text) => text.startsWith('<!--'), closes: (text) => text.includes('-->') },
  ...['pre', 'script', 'style', 'textarea'].map((tag) => {
    const opening = new RegExp(String.raw`^<${tag}\b`, 'i')
    return {
      opens: (text: string) => opening.test(text),
      closes: (text: string) => text.includes(`</${tag}>`),
    }
  }),
]

/** A line of a note's body, and what the lines before it make of it. */
interface BodyLine {
  readonly line: string
  /** Where it starts in the body. */
  readonly from: number
  /** Fenced, or indented as code. */
  readonly isCode: boolean
  /** It opens or closes fenced code. */
  readonly isFence: boolean
  /** Part of a list item it is indented under, or of one of the {@link RAW_BLOCKS}. */
  readonly isNested: boolean
}

function linesOf(body: string): BodyLine[] {
  const lines: BodyLine[] = []
  let from = 0
  /** The column of the text of the list the lines are in, if any. */
  let listText: number | null = null
  // Four spaces make code of a line, unless it goes on with a list or a paragraph.
  let mayIndent = true
  let raw: RawBlock | null = null
  for (const { line: ended, fenced, isFence } of scanLines(body.split('\n'))) {
    const line = ended.replace(/\r$/, '')
    const text = line.trim()
    const isBlank = text === ''
    const isIndented = !isBlank && indentOf(line) >= 4
    const isInList: boolean = listText !== null && indentOf(line) >= listText
    // `$$` opens and closes: the one that opens is not what ends it.
    const afterOpening: string = raw === null ? text.slice(2) : text
    if (raw === null && !fenced && !isIndented && !isInList) {
      raw = RAW_BLOCKS.find(({ opens }) => opens(text)) ?? null
    }
    const isNested: boolean = isInList || raw !== null
    const isCode: boolean = fenced || (isIndented && mayIndent && listText === null)
    lines.push({ line, from, isCode, isFence, isNested })
    if (!isBlank && !isIndented && !isNested) {
      listText = LIST_MARK.exec(line)?.[0].length ?? null
    }
    if (raw?.closes(afterOpening) === true) {
      raw = null
    }
    mayIndent = isBlank || isCode || ATX_HEADING_RE.test(line) || RULE.test(text)
    from += ended.length + 1
  }
  return lines
}

const UNDERLINE = /^ {0,3}(=+|-+)[ \t]*$/
/** A line that starts or goes on with no paragraph. */
const NOT_A_PARAGRAPH =
  /^(?:[ \t]*$|[ \t]*(?:[-*+>|]|\d+[.)])(?:[ \t]|$)| {4}|\t| {0,3}#{1,6}(?:[ \t]|$))/

/** The headings of `source` that open a section, in order. */
export function scanHeadings(source: string): ScannedHeading[] {
  const { body, bodyOffset } = splitFrontmatter(source)
  const linesAbove = source.slice(0, bodyOffset).split('\n').length
  const headings: ScannedHeading[] = []
  /** Where the paragraph an underline would make a heading of starts. */
  let paragraph: { from: number; line: number; text: string } | undefined
  // Text right under a list item or a quote goes on with it.
  let isTaken = false
  for (const [index, { line: text, from, isCode, isNested }] of linesOf(body).entries()) {
    const line = linesAbove + index
    const [, indent = '', marks] = ATX_HEADING_RE.exec(text) ?? []
    const underline = UNDERLINE.exec(text)?.[1]
    const isOutside = !isCode && !isNested
    if (isOutside && marks !== undefined) {
      headings.push({
        from: bodyOffset + from + indent.length,
        line,
        level: marks.length,
        text: cleanHeadingText(text.slice(indent.length)),
      })
    } else if (isOutside && underline !== undefined && paragraph !== undefined) {
      headings.push({
        from: bodyOffset + paragraph.from,
        line: paragraph.line,
        level: underline.startsWith('=') ? 1 : 2,
        text: cleanHeadingText(paragraph.text),
      })
    } else if (isOutside && !isTaken && !NOT_A_PARAGRAPH.test(text)) {
      paragraph ??= { from, line, text }
      continue
    }
    const isContainer = LIST_MARK.test(text) || QUOTE_MARK.test(text)
    isTaken = isNested || isContainer || (isTaken && text.trim() !== '')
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
/** Where a link by reference leads (`[label]: page.md "Title"`), and nothing more on its line. */
const REFERENCE =
  /(?<=^ {0,3}\[[^\]\n]+\]:)(?<target>[ \t]*\S+)(?=(?:[ \t]+(?:"[^"\n]*"|'[^'\n]*'|\([^)\n]*\)))?[ \t]*$)/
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
  readonly target?: string
}

/** A line of Markdown without the marks that say what block it is, or its hidden id. */
function lineText(line: string): string {
  if (RULE.test(line.trim())) {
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
    const { code, wiki, label, title = '', target }: InlineParts = match.groups ?? {}
    const before = markdown.slice(end, match.index)
    mentions += `${before}.${label ?? ''}`
    // A one-word line of a talk, `[Ada]: hello`, looks like a reference: its word stays.
    const word = target === undefined || /https?:/i.test(target) ? ' ' : target
    words += before
    words += code ?? wiki?.replaceAll('|', ' ') ?? (label === undefined ? word : label + title)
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

/** The runs of `lines`, without the ones that only fence code. */
function runsOf(lines: readonly BodyLine[]): LineRun[] {
  const runs: LineRun[] = []
  for (const { line, isCode, isFence } of lines) {
    let run = runs.at(-1)
    if (run?.isCode !== isCode) {
      run = { lines: [], isCode }
      runs.push(run)
    }
    if (!isFence) {
      run.lines.push(line)
    }
  }
  return runs
}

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
  // A comment in a script looks like a title, and each one costs the grammar a look.
  const uncoded = lines.map(({ line, isCode }) => (isCode ? '' : line))
  // The empty line first keeps a rule at the top from being read as frontmatter.
  const heading = authoredTitleOfSource(['', ...uncoded].join('\n'))
  const tags = declaredTags(frontmatter)
  const texts = runsOf(lines).map(({ lines: run, isCode }) =>
    isCode ? run.join('\n') : readProse(run, tags),
  )
  return {
    title: titleGiven(frontmatter, heading, path),
    tags: [...tags.values()],
    text: texts.join(' ').replaceAll(/\s+/g, ' ').trim(),
  }
}

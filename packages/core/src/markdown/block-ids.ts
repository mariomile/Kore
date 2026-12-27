/**
 * Obsidian block ids (Plan 33 C3): a `^id` at the end of a line names that
 * line, so `[[Note#^id]]` links to it and `![[Note#^id]]` embeds it. A `^id`
 * alone on a line names the block just above it (how Obsidian ids a table,
 * a quote or a multi-line paragraph). The marker stays in the file, so the
 * Markdown is unchanged and Obsidian reads the same links.
 */

/** Obsidian's id alphabet: letters, digits and dashes. */
const VALID_ID_RE = /^[\da-z-]+$/i
/** A marker at the end of a line, after whitespace or alone on the line. */
const LINE_ID_RE = /(?:^|[ \t])\^([\da-z-]+)[ \t]*$/i
const ID_ONLY_RE = /^[ \t]*\^[\da-z-]+[ \t]*$/i
/**
 * What Kore hides: a marker of four or more characters (Mario, 2026-11-10).
 * A shorter `^word` at a line end, like `x ^2`, is more likely prose or math
 * than an id, so it stays visible; links to it still resolve.
 */
const HIDDEN_TAIL_RE = /(?:^|[ \t])\^[\da-z-]{4,}[ \t]*$/i
const LIST_ITEM_RE = /^[ \t]*(?:[-*+]|\d+[.)])[ \t]/
/**
 * A code fence, also one nested in a list item or opening one (``- ```sh``).
 * Backticks that close on their own line are inline code, not a fence.
 */
const FENCE_RE = /^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*(`{3,}(?!.*`)|~{3,})/

/** True for a string Obsidian accepts as a block id. */
export function isBlockId(id: string): boolean {
  return VALID_ID_RE.test(id)
}

/** Where a hidden `^id` sits at the end of a line. */
export interface HiddenBlockIdTail {
  /**
   * Where the hidden text starts: the one space or tab before `^` (so the
   * line's own trailing spaces before it stay visible), or 0 at line start.
   */
  readonly start: number
  /** The id stands alone on its line (Obsidian's id for the block above). */
  readonly idOnly: boolean
}

/**
 * The `^id` Kore hides at the end of `line`, or null. The one rule every
 * surface shares, from the editor's hidden marker to search text.
 */
export function hiddenBlockIdTail(line: string): HiddenBlockIdTail | null {
  const match = HIDDEN_TAIL_RE.exec(line)
  if (match === null) {
    return null
  }
  return { start: match.index, idOnly: line.slice(0, match.index).trim() === '' }
}

/** The id a line ends with, or null. */
export function lineBlockId(line: string): string | null {
  return LINE_ID_RE.exec(line)?.[1] ?? null
}

/** The `^id` a note link points at (`[[Plan#^a1b2]]`), or null. */
export function noteLinkBlockId(target: string): string | null {
  const hash = target.lastIndexOf('#')
  if (hash === -1) {
    return null
  }
  const fragment = (target.slice(hash + 1).split('|')[0] ?? '').trim()
  if (!fragment.startsWith('^')) {
    return null
  }
  const id = fragment.slice(1)
  return isBlockId(id) ? id : null
}

/** Six lowercase letters or digits: short, and unlikely to repeat in a note. */
export function newBlockId(random: () => number = Math.random): string {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789'
  let id = ''
  for (let index = 0; index < 6; index += 1) {
    id += alphabet[Math.floor(random() * alphabet.length)] ?? 'a'
  }
  return id
}

/** Every block id in `markdown` outside fenced code, in source order. */
export function blockIdsIn(markdown: string): string[] {
  const ids: string[] = []
  for (const { line, fenced } of scanLines(markdown.split('\n'))) {
    const id = fenced ? null : lineBlockId(line)
    if (id !== null) {
      ids.push(id)
    }
  }
  return ids
}

/** `markdown` with every hidden end-of-line `^id` marker removed, for previews. */
export function withoutBlockIds(markdown: string): string {
  const kept: string[] = []
  // Fenced code is literal: `x ^2` inside a fence is code, not an id.
  for (const { line, fenced } of scanLines(markdown.split('\n'))) {
    const tail = fenced ? null : hiddenBlockIdTail(line)
    if (tail === null) {
      kept.push(line)
    } else if (!tail.idOnly) {
      kept.push(line.slice(0, tail.start).trimEnd())
    }
  }
  return kept.join('\n')
}

/**
 * Body offsets of every hidden `^id` marker outside fenced code: an end-of-line
 * marker with the whitespace before it, or a whole id-only line. Extraction
 * cuts them, so task titles, search text and previews never carry an id.
 */
export function blockIdSpans(body: string): { from: number; to: number }[] {
  const spans: { from: number; to: number }[] = []
  let offset = 0
  for (const { line, fenced } of scanLines(body.split('\n'))) {
    const tail = fenced ? null : hiddenBlockIdTail(line)
    if (tail !== null) {
      const kept = tail.idOnly ? 0 : line.slice(0, tail.start).trimEnd().length
      spans.push({ from: offset + kept, to: offset + line.length })
    }
    offset += line.length + 1
  }
  return spans
}

/** A line of a note, and what fenced code makes of it. */
export interface ScannedLine {
  readonly line: string
  /** Inside fenced code, the lines that open and close it included. */
  readonly fenced: boolean
  /** It opens or closes the code. */
  readonly isFence: boolean
}

/** What opens a list item. */
export const LIST_MARK = /^(?!(?:[ \t]*\*){3,}[ \t]*$)[ \t]*(?:[-*+]|\d{1,9}[.)])(?:[ \t]|$)/

/** The column where the text of the list item `line` opens starts; null when it opens none. */
export function itemColumn(line: string): number | null {
  const mark = LIST_MARK.exec(line)?.[0].trimEnd()
  if (mark === undefined) {
    return null
  }
  const markEnd = indentOf(mark) + mark.trimStart().length
  let column = markEnd
  for (const space of /^[ \t]*/.exec(line.slice(mark.length))?.[0] ?? '') {
    column += space === '\t' ? 4 - (column % 4) : 1
  }
  // Past four spaces the item opens with indented code, one space in; an empty one is as wide.
  return line.length === mark.length || column > markEnd + 4 ? markEnd + 1 : column
}

/** Each line of a note, told apart by whether it is inside fenced code. */
export function* scanLines(lines: readonly string[]): Generator<ScannedLine> {
  let fence: string | null = null
  /** The columns where the text of the list items the lines are in starts, outermost first. */
  const items: number[] = []
  for (const line of lines) {
    const indent = line.trim() === '' ? Infinity : indentOf(line)
    while (indent < (items.at(-1) ?? 0)) {
      items.pop()
      // Code in a list item ends with the item, closed or not.
      fence = null
    }
    // Marks four spaces in are indented code, or text.
    const mayBeFence = indent < (items.at(-1) ?? 0) + 4
    if (fence === null) {
      const column = itemColumn(line)
      if (column !== null) {
        items.push(column)
      }
      fence = mayBeFence ? (FENCE_RE.exec(line)?.[1] ?? null) : null
      yield { line, fenced: fence !== null, isFence: fence !== null }
    } else {
      // The line that closes it has no word after its marks: ```` ```js ```` inside code is code.
      const marks = line.trim()
      const isFence: boolean =
        mayBeFence && marks.startsWith(fence) && !marks.replaceAll(fence.charAt(0), '')
      fence = isFence ? null : fence
      yield { line, fenced: true, isFence }
    }
  }
}

/** A line's indent in columns; a tab counts as four. */
export function indentOf(line: string): number {
  return (/^[ \t]*/.exec(line)?.[0] ?? '').replaceAll('\t', '    ').length
}

function isBlank(line: string): boolean {
  return line.trim() === ''
}

/** A heading written with `#`s: its indent, then its marks. */
export const ATX_HEADING_RE = /^( {0,3})(#{1,6})(?:[ \t]|$)/

/** A line that ends a paragraph run: blank, or a heading (its own block). */
function isBoundary(line: string): boolean {
  return isBlank(line) || ATX_HEADING_RE.test(line)
}

/** The paragraph-like run of non-blank lines around `index`. */
function runAround(lines: readonly string[], index: number): [number, number] {
  let from = index
  if (ATX_HEADING_RE.test(lines[index]!)) {
    return [index, index + 1]
  }
  while (from > 0 && !isBoundary(lines[from - 1]!)) {
    from -= 1
  }
  let to = index + 1
  while (to < lines.length && !isBoundary(lines[to]!)) {
    to += 1
  }
  return [from, to]
}

/** A list item's line through its last nested line. */
function itemBranch(lines: readonly string[], index: number): [number, number] {
  const indent = indentOf(lines[index]!)
  let to = index + 1
  let end = to
  while (to < lines.length) {
    const line = lines[to]!
    if (!isBlank(line)) {
      if (indentOf(line) <= indent) {
        break
      }
      end = to + 1
    }
    to += 1
  }
  return [index, end]
}

function dedent(lines: readonly string[], by: number): string[] {
  return lines.map((line) => {
    let removed = 0
    let at = 0
    while (at < line.length && removed < by && (line[at] === ' ' || line[at] === '\t')) {
      removed += line[at] === '\t' ? 4 : 1
      at += 1
    }
    return line.slice(at)
  })
}

/**
 * The Markdown a `^id` names in `source`: a list item with its children, a
 * paragraph, or (for an id alone on its line) the block above it. Markers are
 * removed from the result. Null when no line carries `id`.
 */
export function extractBlockSection(source: string, id: string): string | null {
  const lines = source.split('\n')
  const scanned = [...scanLines(lines)]
  let index = -1
  for (const [at, entry] of scanned.entries()) {
    if (!entry.fenced && lineBlockId(entry.line) === id) {
      index = at
      break
    }
  }
  if (index === -1) {
    return null
  }
  let range: [number, number]
  if (ID_ONLY_RE.test(lines[index]!)) {
    let above = index - 1
    while (above >= 0 && isBlank(lines[above]!)) {
      above -= 1
    }
    if (above < 0) {
      return null
    }
    // A fenced block can hold blank lines: the block above is the whole fence.
    let from = runAround(lines, above)[0]
    if (scanned[above]?.fenced === true) {
      // `above` closes the fence; its opener is the nearest fence line up.
      from = above - 1
      while (from > 0 && scanned[from]?.isFence !== true) {
        from -= 1
      }
    }
    range = [from, above + 1]
  } else if (LIST_ITEM_RE.test(lines[index]!)) {
    range = itemBranch(lines, index)
  } else {
    range = runAround(lines, index)
  }
  const indent = LIST_ITEM_RE.test(lines[range[0]]!) ? indentOf(lines[range[0]]!) : 0
  const slice = withoutBlockIds(dedent(lines.slice(range[0], range[1]), indent).join('\n')).trim()
  return slice === '' ? null : slice
}

/**
 * The label a `[[Note#^id]]` shows wherever Kore draws it: the note's name,
 * never the id, which means nothing to a reader. An alias
 * (`[[Note#^id|text]]`) wins, and a same-note `[[#^id]]` reads "Link to
 * line". Null for any link that is not a block reference.
 */
export function blockLinkLabel(target: string): string | null {
  if (noteLinkBlockId(target) === null) {
    return null
  }
  const pipe = target.indexOf('|')
  const alias = pipe === -1 ? '' : target.slice(pipe + 1).trim()
  if (alias !== '') {
    return alias
  }
  const link = pipe === -1 ? target : target.slice(0, pipe)
  const note = link.slice(0, link.lastIndexOf('#')).trim()
  return note === '' ? 'Link to line' : note
}

/**
 * The note a `[[...]]` points at, without its alias: `[[Notes/Luca|Luca]]`
 * goes to `Notes/Luca`. The index already reads links this way, so every
 * surface that follows a link (taps, hover previews) must too, or it looks up,
 * and on a miss creates, a note named after the whole bracket text. A `\|`
 * (the alias pipe escaped inside a table cell) splits the same way.
 */
export function wikilinkTarget(target: string): string {
  const pipe = target.indexOf('|')
  if (pipe === -1) {
    return target.trim()
  }
  const head = target.slice(0, pipe)
  return (head.endsWith('\\') ? head.slice(0, -1) : head).trim()
}

/**
 * The label any `[[...]]` shows in place of its source, or null to show the
 * bracketed text. Block references read as {@link blockLinkLabel}; any other
 * link with an alias (`[[Notes/Luca|Luca]]`, Obsidian's form, and `\|`
 * inside a table) shows the alias. The target is untouched: this is display
 * only.
 */
export function wikilinkLabel(target: string): string | null {
  const block = blockLinkLabel(target)
  if (block !== null) {
    return block
  }
  const pipe = target.indexOf('|')
  if (pipe === -1) {
    const short = pathLinkLabel(target)
    return short === target.trim() ? null : short
  }
  const alias = target.slice(pipe + 1).trim()
  return alias === '' ? null : alias
}

/**
 * What an unaliased link to a path shows: the note's name, not the folders
 * it sits in (`Input/Granola/Standup, 2026-11-16.md` reads "Standup,
 * 2026-11-16"). A heading suffix stays. Any other target is returned as is.
 */
export function pathLinkLabel(target: string): string {
  const trimmed = target.trim()
  const hash = trimmed.indexOf('#')
  const path = hash === -1 ? trimmed : trimmed.slice(0, hash)
  const suffix = hash === -1 ? '' : trimmed.slice(hash)
  const name = path.slice(path.lastIndexOf('/') + 1).replace(/\.md$/i, '')
  return name === '' ? trimmed : `${name}${suffix}`
}

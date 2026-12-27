import { wikiLinkSafe } from './edit'
import { isTagName } from './extract'
import { foldTag } from './keys'
import { scanInlineSegments } from './scan'

/**
 * Rich-title derivations: a note may legally embed markup in its title
 * (`Meeting with [[Ada Lovelace|Ada]]`). The raw title stays the note's
 * identity everywhere; these two functions derive the reader-facing display
 * form and the linkable wiki-link target form from it. They are intentionally
 * different renderings — see each doc comment.
 */

/**
 * The title as a reader sees it: wiki links flatten to their display text
 * (alias, else target) and markdown links to their text, through the canonical
 * grammar — so a `[[x]]` inside a code span stays literal, exactly as the
 * editor renders it.
 */
export function displayNoteTitle(title: string): string {
  // Only a `[…]` link or a `<…>` autolink reads differently from its source
  // (a bare URL shows as written), so a title with neither is its own display
  // form. Most titles are, and skipping the parse matters where thousands are
  // shown at once: the Graph labelled every note through it, ~250 ms at 4x CPU.
  if (!title.includes('[') && !title.includes('<')) {
    return title
  }
  return scanInlineSegments(title)
    .map((segment) => {
      switch (segment.kind) {
        case 'text':
          return segment.text
        case 'wikiLink':
          return segment.alias ?? segment.target
        case 'link':
          return segment.text
      }
    })
    .join('')
}

/**
 * A complete `[[target]]` / `[[target|alias]]` embedded in a title. Mirrors the
 * grammar's inner-character rule (no `[`, `]`, or newline inside), but is
 * deliberately context-free: unlike {@link displayNoteTitle} it flattens links
 * even inside code spans, because the derived form must never carry `[[` — a
 * target that still contains wiki syntax could not be written into a link.
 */
const EMBEDDED_WIKI_LINK_RE = /\[\[([^[\]\n]*)\]\]/g

/** The title with embedded links flattened, or `null` when nothing was replaced. */
function renderEmbeddedWikiLinks(title: string): string | null {
  let replaced = false
  const rendered = title.replaceAll(EMBEDDED_WIKI_LINK_RE, (match, inner: string) => {
    const pipe = inner.indexOf('|')
    const target = (pipe === -1 ? inner : inner.slice(0, pipe)).trim()
    if (target === '') {
      return match // a whitespace-only target is not a link; keep it literal
    }
    replaced = true
    const alias = pipe === -1 ? '' : inner.slice(pipe + 1).trim()
    return alias || target
  })
  return replaced ? rendered : null
}

/**
 * The level-1 ATX heading that opens a body, blank lines before it allowed.
 * Indented four spaces it would be code, so three is the most.
 */
const LEADING_HEADING_RE = /^(?:[ \t]*\r?\n)* {0,3}#[ \t]([^\n]*)\n?/

/** The text of the H1 that opens `body`, or null when it opens with anything else. */
export function openingHeading(body: string): string | null {
  const text = LEADING_HEADING_RE.exec(body)?.[1]
  return text === undefined ? null : text.replace(/[ \t]#+\s*$/, '').trim()
}

/**
 * The body without its leading H1 line, for surfaces that present the title
 * separately — the note-grid card renders its own title row, so repeating
 * the heading inside the preview would say the note's name twice. Only the
 * heading {@link openingHeading} reads counts as the title; any later or
 * deeper heading is content and stays.
 */
export function stripLeadingHeading(body: string): string {
  return body.replace(LEADING_HEADING_RE, '')
}

/** Whether a trimmed line is made only of `#tag`s the card already shows. */
function isShownTagLine(line: string, shownTags: readonly string[]): boolean {
  if (line === '') return false
  const shown = new Set(shownTags.map(foldTag))
  return line
    .split(/\s+/)
    .every(
      (token) =>
        token.startsWith('#') && isTagName(token.slice(1)) && shown.has(foldTag(token.slice(1))),
    )
}

/**
 * `body` without a leading line made only of `#tag`s that `shownTags` already
 * carries — the habit of opening a note with its type (`#meeting`), which a
 * card shows again in its footer. A line with any other word, or a tag the
 * card does not show, stays.
 */
export function stripLeadingTagLine(body: string, shownTags: readonly string[]): string {
  const match = /^\s*([^\n]*)\n?/.exec(body)
  return isShownTagLine(match?.[1]?.trim() ?? '', shownTags)
    ? body.slice(match?.[0].length ?? 0)
    : body
}

/**
 * `body` without a closing line made only of shown `#tag`s — the other habit,
 * tagging a note at its end — by the same rule as {@link stripLeadingTagLine}.
 */
export function stripTrailingTagLine(body: string, shownTags: readonly string[]): string {
  // String scans, not a `$`-anchored regex: that retries from every offset
  // and goes quadratic on a long single paragraph.
  const end = body.trimEnd().length
  const lineStart = body.lastIndexOf('\n', end - 1) + 1
  return isShownTagLine(body.slice(lineStart, end).trim(), shownTags)
    ? body.slice(0, Math.max(0, lineStart - 1))
    : body
}

/**
 * The wiki-link target form of a title: embedded links flattened, then made
 * wiki-link safe. A title with no embedded links returns byte-for-byte, so an
 * ordinary title keeps its exact identity (`Project  Atlas` with two spaces
 * stays itself). A degenerate title whose derived form collapses to the empty
 * string falls back to the raw title rather than emitting an empty target.
 */
export function wikiLinkTargetForTitle(title: string): string {
  const rendered = renderEmbeddedWikiLinks(title)
  if (rendered === null) {
    return title
  }
  return wikiLinkSafe(rendered) || title
}

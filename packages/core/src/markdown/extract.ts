import type { SyntaxNode, Tree } from '@meowdown/markdown'
import { dateFromDailyPath, hasPlaceholderFileName, isDaily } from '../graph/paths'
import { getVaultLayout } from '../graph/vault-layout'
import {
  attachmentReferenceCandidates,
  isAttachmentEmbedTarget,
  wikiEmbedAssetPath,
} from './asset-paths'
import { blockIdSpans } from './block-ids'
import { embedSnapshotText } from './embed-snapshot'
import { parseFrontmatter, splitFrontmatter } from './frontmatter'
import { parseBody } from './grammar'
import { foldKey, foldTag } from './keys'
import { parseInlineLink } from './link-syntax'
import { displayNoteTitle } from './note-title'
import { headingLevelOf } from './node-types'
import {
  plainTextOfRange,
  plainTextSpans,
  unescapeMarkdownText,
  WORD_BREAK,
  type Cut,
  type PlainTextSpans,
} from './plain-text'
import { isPreviewNoiseNode, isPreviewWordBreak, previewSpans } from './preview-noise'
import { buildPreviewText } from './preview-text'
import { taskListBullet } from './round-task'
import { taskBreadcrumbs } from './task-breadcrumbs'
import { firstDue } from './task-due'
import { parseTaskMarker } from './task-marker'
import { isWikiNodeName, wikiBracketStart } from './wiki-nodes'
import type {
  AssetRef,
  Frontmatter,
  Heading,
  MarkdownLink,
  ParsedNote,
  ParsedTask,
  Span,
  WikiLink,
} from './model'

export { attachmentReferenceCandidates, canonicalAssetPath } from './asset-paths'

/**
 * Extraction (Plan 03): one walk of the Lezer tree derives every entity the
 * indexer (Plan 04) consumes. All positions are mapped back to **original-file**
 * coordinates by adding the frontmatter `bodyOffset`. Pure and unit-tested.
 *
 * Note: `@lezer/markdown` does not emit nodes for plain text — text is the gaps
 * between markup. So plain-text is the body minus the syntax ("*Mark*"/URL)
 * ranges, and tags are scanned from the body while skipping code/URL regions.
 */

// A `#tag`: boundary, a leading letter, then tag chars. Excludes `##`, `#123`, `a#b`.
const TAG_RE = /(^|\s)#(\p{L}[\p{L}\p{N}/_-]*)/gu
// The name grammar alone (no `#`, anchored) — the single source for "could
// this string ever be a tag?" checks (e.g. settings' pinned filter tags).
const TAG_NAME_RE = /^\p{L}[\p{L}\p{N}/_-]*$/u

/**
 * Is `value` a possible tag name (the `#tag` grammar without the `#`)? A name
 * this rejects — spaces, leading digit, empty — can never be produced by the
 * indexer, so a filter built on it would match nothing, forever.
 */
export function isTagName(value: string): boolean {
  return TAG_NAME_RE.test(value)
}

/**
 * The body's plain text with each saved post-embed comment read as the post
 * it holds (see `embed-snapshot.ts`) rather than as its JSON.
 */
function plainTextWithEmbeds(
  body: string,
  spans: PlainTextSpans,
  embeds: readonly (Span & { text: string })[],
): string {
  if (embeds.length === 0) {
    return plainTextOfRange(body, 0, body.length, spans)
  }
  const parts: string[] = []
  let pos = 0
  for (const embed of embeds) {
    parts.push(plainTextOfRange(body, pos, embed.from, spans), embed.text)
    pos = embed.to
  }
  parts.push(plainTextOfRange(body, pos, body.length, spans))
  return parts
    .filter((part) => part !== '')
    .join(' ')
    .replaceAll(/\s+/g, ' ')
    .trim()
}

/** Names whose source range is markup to drop from plain text. */
function isSyntaxNode(name: string): boolean {
  return name.endsWith('Mark') || name === 'URL' || name === 'CodeInfo' || name === 'TaskMarker'
}

/**
 * Syntax that separates words instead of wrapping them: a `---` rule, and a
 * table's pipes and `| --- |` row. Dropped like any syntax, but as a
 * {@link Cut} `gap`, so neighbouring cells stay apart.
 */
function isSeparatorSyntaxNode(name: string): boolean {
  return name === 'HorizontalRule' || name === 'TableDelimiter'
}

/** Names whose range should not yield tags (code keeps `#` literal; URLs have `#frag`). */
function isTagExcludedNode(name: string): boolean {
  return (
    name === 'InlineCode' ||
    name === 'FencedCode' ||
    name === 'CodeBlock' ||
    name === 'URL' ||
    isWikiNodeName(name)
  )
}

/**
 * Body offsets {@link collectTags} skips: fenced/indented/inline code, URLs,
 * and wiki targets. Tag edits that claim to drop only indexed tokens must
 * consult the same ranges, or a Type-chip remove rewrites example markup.
 */
export function tagExcludedRanges(body: string): Span[] {
  const ranges: Span[] = []
  parseBody(body).iterate({
    enter: (node) => {
      if (isTagExcludedNode(node.name)) {
        ranges.push({ from: node.from, to: node.to })
        return false
      }
      return true
    },
  })
  return ranges
}

function isLiteralPlainTextNode(name: string): boolean {
  return name === 'InlineCode' || name === 'FencedCode' || name === 'CodeBlock'
}

/** The text of a heading as written: without its `#`s, or without the line under it. */
export function cleanHeadingText(raw: string): string {
  const newline = raw.indexOf('\n')
  if (newline !== -1) {
    return unescapeMarkdownText(raw.slice(0, newline).trim()) // setext: heading text is the first line
  }
  const text = raw
    .replace(/^#{1,6}[ \t]*/, '')
    .replace(/[ \t]*#*[ \t]*$/, '')
    .trim()
  return unescapeMarkdownText(text)
}

/** GitHub-style anchor slug. */
function slugify(text: string): string {
  return text
    .toLowerCase()
    .trim()
    .replaceAll(/[^\p{L}\p{N}\s-]/gu, '')
    .replaceAll(/\s+/g, '-')
}

function hostOf(href: string): string | undefined {
  try {
    const url = new URL(href)
    if (url.protocol === 'http:' || url.protocol === 'https:') {
      return url.hostname
    }
  } catch {
    // relative or non-URL href — no domain
  }
  return undefined
}

function stringField(frontmatter: Frontmatter, key: string): string | undefined {
  const value = (frontmatter as Record<string, unknown>)[key]
  return typeof value === 'string' ? value : undefined
}

function basename(path: string): string {
  const file = path.split('/').pop() ?? path
  return file.replace(/\.md$/i, '')
}

function readWikiLink(body: string, from: number, to: number, offset: number): WikiLink {
  const inner = body.slice(from + 2, to - 2)
  const pipe = inner.indexOf('|')
  // In a table's cell the bar is written `\|`, and the backslash is no name.
  const target = unescapeMarkdownText(
    (pipe === -1 ? inner : inner.slice(0, pipe).replace(/\\$/, '')).trim(),
  )
  const alias =
    pipe === -1 ? undefined : unescapeMarkdownText(inner.slice(pipe + 1).trim()) || undefined
  return { target, alias, from: from + offset, to: to + offset }
}

function readLink(body: string, from: number, to: number, offset: number): MarkdownLink | null {
  const parsed = parseInlineLink(body.slice(from, to))
  if (!parsed) {
    return null // reference-style or otherwise non-inline link — skipped this wave
  }
  const { href, text } = parsed
  return {
    href,
    text,
    from: from + offset,
    to: to + offset,
    domain: hostOf(href),
  }
}

function lineEndAfter(body: string, from: number): number {
  const newline = body.indexOf('\n', from)
  return newline === -1 ? body.length : newline
}

/**
 * Resolve a `Task` Lezer node (the marker starts at `from`) into a
 * {@link ParsedTask}, or `null` when the checkbox isn't a bullet-list task.
 * Round (`+`) and square (`-`/`*`) checkboxes both project — a checklist
 * belongs on the Tasks page whichever bullet it was written with. `text` is
 * the marker line minus its syntax; `raw` is that physical line verbatim from
 * the marker onward for the write-back guard.
 */
function readTask(
  body: string,
  taskNode: SyntaxNode,
  bodyOffset: number,
  spans: PlainTextSpans,
  wikiLinks: WikiLink[],
  tagExcluded: Span[],
): Omit<ParsedTask, 'section'> | null {
  const { from, to } = taskNode
  if (taskListBullet(body, taskNode) === null) {
    return null
  }
  const marker = parseTaskMarker(body.slice(from, from + 3))
  if (marker === null) {
    return null
  }
  const lineEnd = lineEndAfter(body, from)
  const markerOffset = from + bodyOffset
  const tags: string[] = []
  for (const match of body.slice(from, lineEnd).matchAll(TAG_RE)) {
    if (inAnyRange(from + (match.index ?? 0) + match[1]!.length, tagExcluded)) {
      continue
    }
    const key = foldTag(match[2]!)
    if (!tags.includes(key)) {
      tags.push(key)
    }
  }
  return {
    tags,
    text: plainTextOfRange(body, from, lineEnd, spans),
    breadcrumbs: taskBreadcrumbs(body, taskNode, spans),
    raw: body.slice(from, lineEnd),
    checked: marker.checked,
    markerOffset,
    // The due window is the task node's full span, not just the marker
    // line — a `[[YYYY-MM-DD]]` on a wrapped or child line still counts.
    ...firstDue(body, bodyOffset, wikiLinks, markerOffset, to + bodyOffset),
  }
}

/**
 * The section a task at `offset` sits in: the nearest top-level heading above
 * it, unless that heading is the H1 title. `sections` are in document order.
 */
function taskSection(sections: readonly Heading[], offset: number): string | null {
  let nearest: Heading | undefined
  for (const heading of sections) {
    if (heading.from >= offset) {
      break
    }
    nearest = heading
  }
  return nearest === undefined || nearest.level === 1 || nearest.text === '' ? null : nearest.text
}

function inAnyRange(index: number, ranges: Span[]): boolean {
  return ranges.some((range) => index >= range.from && index < range.to)
}

/**
 * The tag names a note's frontmatter `tags:` key declares — the second
 * membership source beside body `#hashtags` (TDR 0005 amendment). Accepts the
 * shapes Obsidian writes: a YAML list (`[a, b]` or a block list) or one string
 * of comma- or space-separated names. A leading `#` is tolerated, and anything
 * the `#tag` grammar would reject (a number, a name with spaces) is skipped,
 * so a frontmatter tag is always one a body hashtag could also have produced.
 */
export function frontmatterTagNames(frontmatter: Readonly<Record<string, unknown>>): string[] {
  const value = frontmatter['tags']
  const entries =
    typeof value === 'string' ? value.split(/[\s,]+/u) : Array.isArray(value) ? value : []
  const names: string[] = []
  for (const entry of entries) {
    if (typeof entry !== 'string') {
      continue
    }
    const name = entry.trim().replace(/^#+/u, '')
    if (isTagName(name)) {
      names.push(name)
    }
  }
  return names
}

/**
 * The `#tags` one piece of inline text carries (a task line, say), by the
 * indexer's own rules: code, URLs and wiki targets yield none. Deduped
 * case-insensitively, first-seen casing kept.
 */
export function inlineTagNames(text: string): string[] {
  // No `#`, no tag: most task lines skip the parse (the Tasks screen runs
  // this over every open task to fill its tag filter).
  if (!text.includes('#')) {
    return []
  }
  const tags = new Map<string, string>()
  collectTags(text, tagExcludedRanges(text), tags)
  return [...tags.values()]
}

/**
 * The folded tags of the body's membership lines: a paragraph made only of
 * `#tag` tokens that opens the body (or follows its leading H1) or closes it.
 * That is the line `appendBodyTag` writes, and the one the editor folds into
 * the Type field; a `#tag` anywhere else is a mention, not membership.
 */
export function membershipLineTags(body: string): string[] {
  const paragraphs = body.split(/\n[ \t]*\n/u).map((part) => part.trim())
  const blocks = paragraphs.filter((part) => part !== '')
  const candidates: string[] = []
  const first = blocks[0]
  if (first !== undefined) {
    const lines = first.split('\n')
    if (/^#\s/u.test(lines[0] ?? '')) {
      const rest = lines.slice(1).join('\n').trim()
      candidates.push(rest !== '' ? rest : (blocks[1] ?? ''))
    } else {
      candidates.push(first)
    }
  }
  const last = blocks.at(-1)
  if (last !== undefined && blocks.length > 1) {
    candidates.push(last)
  }
  const keys = new Set<string>()
  for (const candidate of candidates) {
    if (candidate === '' || candidate.replaceAll(TAG_RE, '').trim() !== '') {
      continue
    }
    for (const match of candidate.matchAll(TAG_RE)) {
      keys.add(foldTag(match[2]!))
    }
  }
  return [...keys]
}

/**
 * The tags the frontmatter declares, by their folded names, to add the `#tags`
 * of the text to: the declared ones are the note's types, and their spelling
 * wins over a later mention of the same tag.
 */
export function declaredTags(frontmatter: Frontmatter): Map<string, string> {
  const tags = new Map<string, string>()
  for (const tag of frontmatterTagNames(frontmatter)) {
    const key = foldTag(tag)
    if (!tags.has(key)) {
      tags.set(key, tag)
    }
  }
  return tags
}

/** Add the `#tags` of `body` outside `excluded` to `into`, by their folded names; the first spelling stays. */
export function collectTags(body: string, excluded: Span[], into: Map<string, string>): void {
  for (const match of body.matchAll(TAG_RE)) {
    // Both groups are mandatory in TAG_RE, so a match always populates them.
    const hashIndex = (match.index ?? 0) + match[1]!.length
    if (inAnyRange(hashIndex, excluded)) {
      continue
    }
    const tag = match[2]!
    const key = foldTag(tag)
    if (!into.has(key)) {
      into.set(key, tag) // dedupe case-insensitively, keep first-seen casing
    }
  }
}

/**
 * The title the note's *content* authors — explicit frontmatter `title:`,
 * else the first non-empty H1 — or `null` when {@link titleGiven} would fall
 * back to the path (daily date or filename stem). The one definition both
 * derivation and the {@link hasAuthoredTitle} predicate share, so "is this
 * note titled?" can never drift from how the title is actually derived.
 */
function authoredTitle(frontmatter: Frontmatter, headings: Heading[]): string | null {
  return frontmatterTitle(frontmatter) ?? firstHeadingTitle(headings)
}

function frontmatterTitle(frontmatter: Frontmatter): string | null {
  return stringField(frontmatter, 'title')?.trim() || null
}

/** The text of the note's first non-empty H1, or `null` when it has none. */
export function firstHeadingTitle(headings: readonly Heading[]): string | null {
  const h1 = headings.find((heading) => heading.level === 1 && heading.text)
  return h1 ? h1.text : null
}

/**
 * Does the note carry an authored title (frontmatter `title:` or a non-empty
 * H1), rather than falling back to its filename? E.g. the Plan 17c migration
 * skips unauthored ULID notes — there is nothing readable to rename them to.
 */
export function hasAuthoredTitle(note: Pick<ParsedNote, 'frontmatter' | 'headings'>): boolean {
  return authoredTitle(note.frontmatter, note.headings) !== null
}

/**
 * Every line that could open or underline an H1, anywhere in a container
 * (blockquote, list item): an ATX `#` after any run of container markers, or a
 * setext `===` underline. A deliberate superset of what the parser accepts —
 * a miss here would hide a title, a false hit only costs one more parse.
 */
const H1_CANDIDATE_LINE = /^[ \t>*+\-\d.)]*#(?:[ \t\r]|$)|^[ \t>]*=+[ \t]*\r?$/gm

/** Prefix parses to try before one full parse is cheaper than another prefix. */
const MAX_PREFIX_PARSES = 3

function authoredTitleOfPrefix(source: string): string | null {
  const parsed = parseNote({ path: '', source })
  return authoredTitle(parsed.frontmatter, parsed.headings)
}

/**
 * The title `source` authors (frontmatter `title:` or its first non-empty H1),
 * or `null` when it authors none — the same answer as {@link hasAuthoredTitle}
 * on a full {@link parseNote}, without parsing the whole note. Markdown block
 * structure is decided top-down, so the note cut right after an H1 candidate
 * line parses its headings exactly like the full note does. A long note
 * typically has its title near the top: the editor asks this on every save,
 * and a full parse of a 300k-character note blocked the main thread for
 * ~170 ms each time.
 */
export function authoredTitleOfSource(source: string): string | null {
  const { body, bodyOffset } = splitFrontmatter(source)
  let parses = 0
  for (const candidate of body.matchAll(H1_CANDIDATE_LINE)) {
    if (parses === MAX_PREFIX_PARSES) {
      return authoredTitleOfPrefix(source)
    }
    parses += 1
    const lineEnd = body.indexOf('\n', candidate.index)
    const end = bodyOffset + (lineEnd === -1 ? body.length : lineEnd)
    const title = authoredTitleOfPrefix(source.slice(0, end))
    if (title !== null) {
      return title
    }
  }
  // No H1 anywhere: only the frontmatter can title the note.
  return authoredTitleOfPrefix(source.slice(0, bodyOffset))
}

/**
 * Is the file name this note's name, rather than the H1 it opens with? Only
 * in a vault that names files after titles (`noteFileNames: 'title'`, an
 * Obsidian vault), as Obsidian does: there an H1 that differs from the file
 * name is a heading in the text (eight CVs that all open with `# Mario
 * Miletta`, a hundred meeting notes under `# Granola Notes`), not a name.
 * An explicit frontmatter `title:` still names the note, and so does the H1
 * of a daily note or of a ⌘N note still on its placeholder file name.
 */
export function fileNameNamesNote(
  frontmatter: Frontmatter,
  heading: string,
  path: string,
): boolean {
  if (getVaultLayout().noteFileNames !== 'title' || isDaily(path) || hasPlaceholderFileName(path)) {
    return false
  }
  const fmTitle = stringField(frontmatter, 'title')
  if (fmTitle !== undefined && fmTitle.trim() !== '') {
    return false
  }
  // Compared as read: `# [[Resources/HEART Framework|HEART Framework]]` in
  // `HEART Framework.md` already says the file name.
  return foldKey(displayNoteTitle(heading)) !== foldKey(basename(path))
}

/**
 * What a note shown under its drawn name (no `#` title line, or one that is
 * only a heading) is named by, so renaming that name edits the right thing:
 * its frontmatter `title:`, its file name in a vault that names files after
 * titles (Obsidian), or else nothing yet, and the new name becomes the note's
 * `#` title line. Reads only the frontmatter (`source` may be the header).
 */
export type DrawnNameSource = 'frontmatter' | 'fileName' | 'titleLine'

export function drawnNameSource(source: string, path: string): DrawnNameSource {
  const fmTitle = stringField(parseFrontmatter(splitFrontmatter(source).raw).data, 'title')
  if (fmTitle !== undefined && fmTitle.trim() !== '') {
    return 'frontmatter'
  }
  if (
    getVaultLayout().noteFileNames === 'title' &&
    !isDaily(path) &&
    !hasPlaceholderFileName(path)
  ) {
    return 'fileName'
  }
  return 'titleLine'
}

/** The name of the note at `path` whose first H1 is `heading`, or which has none. */
export function titleGiven(frontmatter: Frontmatter, heading: string | null, path: string): string {
  const authored = frontmatterTitle(frontmatter) ?? heading
  if (authored !== null && !fileNameNamesNote(frontmatter, authored, path)) {
    return authored
  }
  if (isDaily(path)) {
    const date = dateFromDailyPath(path)
    if (date) {
      return date
    }
  }
  return basename(path)
}

/**
 * A `[[target]]` / `[[target|alias]]` occurrence in the frontmatter region.
 * Mirrors the body grammar's reserved set: no brackets, pipe, or newlines
 * inside either part (YAML string values hold these links quoted).
 */
const FRONTMATTER_WIKI_RE = /\[\[([^[\]|\r\n]+)(\|[^[\]\r\n]*)?\]\]/g

/** A top-level YAML key at the start of a line: `company:`, `"Due date":`. */
const FRONTMATTER_KEY_RE = /^(?:"([^"\r\n]+)"|'([^'\r\n]+)'|([^\s#'"\-:][^:\r\n]*?))\s*:(?:\s|$)/

/**
 * The top-level frontmatter key a header position belongs to: the key on its
 * own line (`company: "[[Acme]]"`), or the nearest key above it when the
 * position sits in an indented or `- ` list item (`expertise:` then
 * `  - "[[Product Discovery]]"`). Undefined when no key owns the position
 * (the opening fence, a stray line). This is the relation's name: what turns
 * a frontmatter link into a named edge of the graph.
 */
export function frontmatterKeyAt(header: string, index: number): string | undefined {
  const lines = header.slice(0, index).split('\n')
  // The last line holds the position itself; anything after it is irrelevant.
  lines[lines.length - 1] = header.slice(index - (lines.at(-1)?.length ?? 0)).split('\n')[0] ?? ''
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    const line = (lines[i] ?? '').replace(/\r$/, '')
    if (line === '---') {
      return undefined
    }
    const match = FRONTMATTER_KEY_RE.exec(line)
    if (match !== null) {
      const key = (match[1] ?? match[2] ?? match[3] ?? '').trim()
      return key === '' ? undefined : key
    }
    // Only continuation lines (indented, or list items) inherit the key above.
    if (line !== '' && !/^[\s-]/.test(line)) {
      return undefined
    }
  }
  return undefined
}

/**
 * Parse one note's full source into the stable {@link ParsedNote} contract.
 * `bodyTree` is the body's parse when the caller already has it (the indexer
 * parses long notes across tasks, see `parseBodyPaced`).
 */
export function parseNote(input: { path: string; source: string; bodyTree?: Tree }): ParsedNote {
  const { path, source } = input
  const { raw, body, bodyOffset } = splitFrontmatter(source)
  const { data: frontmatter, warning } = parseFrontmatter(raw)
  const tree = input.bodyTree ?? parseBody(body)

  const wikiLinks: WikiLink[] = []
  const links: MarkdownLink[] = []
  const headings: Heading[] = []
  const assets: AssetRef[] = []
  const cuts: Cut[] = [] // body coords — syntax to drop from plain text
  const tagExcluded: Span[] = [] // body coords — regions that don't yield tags
  const literalPlainText: Span[] = [] // body coords — regions that render backslashes literally
  const previewNoise: Cut[] = [] // body coords — noise the preview drops on top of `cuts`
  const previewHeadings: Span[] = [] // body coords — section headings, scaffolding to the preview
  const tableNodes: SyntaxNode[] = [] // `Table` nodes, rewritten for the preview after the walk
  const taskNodes: SyntaxNode[] = [] // body coords — `Task` nodes, resolved after the walk
  const embedSnapshots: (Span & { text: string })[] = [] // body coords — saved post-embed comments

  tree.iterate({
    enter: (node) => {
      const { name, from, to } = node

      if (isSyntaxNode(name)) {
        cuts.push({ from, to })
      } else if (isSeparatorSyntaxNode(name)) {
        cuts.push({ from, to, text: WORD_BREAK })
      }
      if (name === 'Task') {
        // Resolve after the walk: the child `TaskMarker`/emphasis cuts this task
        // needs to strip its text — and the `[[date]]` due-date link inside it —
        // aren't collected until their own `enter`. The node span bounds the
        // due-date search to this task.
        taskNodes.push(node.node)
      }
      if (isTagExcludedNode(name)) {
        tagExcluded.push({ from, to })
      }
      if (isLiteralPlainTextNode(name)) {
        literalPlainText.push({ from, to })
      }
      if (name === 'Comment') {
        const embedText = embedSnapshotText(body.slice(from, to))
        if (embedText !== null) {
          embedSnapshots.push({ from, to, text: embedText })
        }
      }
      const nodeStart = body.slice(from, Math.min(to, from + 8))
      if (isPreviewNoiseNode(name, nodeStart)) {
        previewNoise.push(
          isPreviewWordBreak(name, nodeStart) ? { from, to, text: WORD_BREAK } : { from, to },
        )
      }

      if (name === 'Table') {
        tableNodes.push(node.node)
      }

      if (isWikiNodeName(name)) {
        const bracketStart = wikiBracketStart(node)
        const wiki = readWikiLink(body, bracketStart, to, bodyOffset)
        // A reader sees an aliased link as its alias alone: the preview drops
        // `[[target|` and `]]`, while the search text keeps both halves.
        if (name === 'Wikilink' && wiki.alias !== undefined) {
          const pipe = body.indexOf('|', bracketStart)
          previewNoise.push({ from: bracketStart, to: pipe + 1 }, { from: to - 2, to })
        }
        // `![[photo.png]]` names a file, not a note: it must never become a
        // backlink row or resolve through the note-key tiers. An unsafe
        // target (traversal, hidden components) stays a visible wiki link
        // that resolves to nothing, never an asset row.
        const assetPath =
          name === 'WikiEmbed' && isAttachmentEmbedTarget(wiki.target)
            ? wikiEmbedAssetPath(wiki.target)
            : null
        if (assetPath !== null) {
          assets.push({ path: assetPath, from: wiki.from, to: wiki.to })
        } else {
          wikiLinks.push(wiki)
        }
        return false
      }

      const headingLevel = headingLevelOf(node)
      if (headingLevel !== null) {
        // The H1 is the title, shown next to every preview; a deeper heading
        // labels a section, and the preview shows the prose under it.
        ;(headingLevel === 1 ? previewNoise : previewHeadings).push({
          from,
          to,
        })
        const text = cleanHeadingText(body.slice(from, to))
        // `isTop` is the `Document` node: a heading anywhere else is nested in a
        // blockquote or list item, so it never opens or ends a real section.
        const topLevel = node.node.parent?.type.isTop === true
        headings.push({
          level: headingLevel,
          text,
          slug: slugify(text),
          topLevel,
          from: from + bodyOffset,
          to: to + bodyOffset,
        })
        return true
      }

      if (name === 'Link' || name === 'Image') {
        const link = readLink(body, from, to, bodyOffset)
        if (link) {
          const candidates = attachmentReferenceCandidates(path, link.href)
          if (candidates.length > 0) {
            // One authored reference, several spellings of the same file: the
            // span is shared, and consumers treat `assets` as a path set.
            for (const candidate of candidates) {
              assets.push({ path: candidate, from: link.from, to: link.to })
            }
          } else {
            links.push(link)
          }
        }
        return true
      }

      return true
    },
  })

  // Frontmatter wiki links (TDR 0005 relations, and any `[[…]]` a tool wrote
  // into the header): the region above the body is YAML, which the markdown
  // tree never sees, so a plain scan lifts them. Spans are file-absolute like
  // every other span, so the index projection, backlink context, and the
  // retitle splice treat them exactly like body links.
  if (bodyOffset > 0) {
    const headerLinks: WikiLink[] = []
    const header = source.slice(0, bodyOffset)
    for (const match of header.matchAll(FRONTMATTER_WIKI_RE)) {
      const target = (match[1] ?? '').trim()
      if (target === '') {
        continue
      }
      const alias = match[2]?.slice(1)
      const relation = frontmatterKeyAt(header, match.index)
      headerLinks.push({
        target,
        ...(alias === undefined ? {} : { alias }),
        ...(relation === undefined ? {} : { relation }),
        from: match.index,
        to: match.index + match[0].length,
      })
    }
    wikiLinks.unshift(...headerLinks)
  }

  const tags = declaredTags(frontmatter)
  const memberTags = new Set(tags.keys())
  for (const key of membershipLineTags(body)) {
    memberTags.add(key)
  }
  collectTags(body, tagExcluded, tags)

  // Obsidian `^id` anchors (Plan 33 C3) are addresses, not words: no task
  // title, search text or preview carries one.
  cuts.push(...blockIdSpans(body))
  const plainSpans = plainTextSpans(cuts, literalPlainText)

  const tasks: ParsedTask[] = []
  const sections = headings.filter((heading) => heading.topLevel)
  for (const taskNode of taskNodes) {
    const task = readTask(body, taskNode, bodyOffset, plainSpans, wikiLinks, tagExcluded)
    if (task) {
      tasks.push({
        ...task,
        section: taskSection(sections, task.markerOffset),
      })
    }
  }

  return {
    path,
    id: stringField(frontmatter, 'id'),
    title: titleGiven(frontmatter, firstHeadingTitle(headings), path),
    frontmatter,
    frontmatterWarning: warning,
    wikiLinks,
    links,
    tags: [...tags.values()],
    memberTags: [...memberTags],
    headings,
    assets,
    tasks,
    text: plainTextWithEmbeds(body, plainSpans, embedSnapshots),
    previewText: buildPreviewText(body, {
      noise: [...cuts, ...previewNoise],
      headings: previewHeadings,
      tables: tableNodes,
      spans: previewSpans(body, literalPlainText),
      literalRanges: literalPlainText,
    }),
  }
}

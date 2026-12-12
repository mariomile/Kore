import {
  detectConflictMarkers,
  parseNoteAppearanceFromSource,
  splitFrontmatter,
  wikiEmbedKind,
} from '@kore/core'
import { parseBodyEmbeds } from '@/components/body-embeds'
import { checkRoundTrip } from './roundtrip'
import { withDateLinks } from './static-day-dates'

/**
 * Whether a daily note may be drawn as static text while the stream scrolls
 * (see `DailyDay`), and with which body.
 *
 * The static drawing is meowdown's read-only view in the editor's own
 * classes. It matches the editor pixel for pixel on plain writing: text,
 * headings, lists, quotes, wiki links, tags, links, images (the static
 * picture is given the editor's box, see `editorImageSize`), X and YouTube
 * post cards, and dates typed as plain text (drawn as the editor's chip, see
 * `withDateLinks`). Everything the live pane draws with a part the static
 * view lacks keeps its editor instead, so a row never changes height when
 * its editor takes over:
 *
 * - a cover or an icon in the frontmatter (they sit above the editor),
 * - sync conflict markers and notes the editor opens read-only,
 * - a plain date in brackets (see `withDateLinks`),
 * - note and base embeds under the editor,
 * - embedded files, code fences (collections, diagrams, link embeds), math,
 *   tables, callouts, raw HTML and attached files.
 *
 * Returns the body to draw, or null when the day needs its editor.
 */
/**
 * Bounded LRU of {@link parsedBody}: the two meowdown parses it runs cost a
 * couple of milliseconds per day, and a scroll revisits the same days.
 */
const PARSED_CACHE_CAP = 128
const parsedCache = new Map<string, string | null>()

/**
 * The body to draw, judged on meowdown's parse: null when the editor would
 * not own it losslessly (the session's own gate), else the body with its
 * plain dates as date links.
 */
function parsedBody(body: string): string | null {
  if (parsedCache.has(body)) {
    const cached = parsedCache.get(body) ?? null
    parsedCache.delete(body)
    parsedCache.set(body, cached)
    return cached
  }
  const drawn = body.trim() !== '' && checkRoundTrip(body) === 'lossy' ? null : withDateLinks(body)
  parsedCache.set(body, drawn)
  if (parsedCache.size > PARSED_CACHE_CAP) {
    const oldest = parsedCache.keys().next().value
    if (oldest !== undefined) {
      parsedCache.delete(oldest)
    }
  }
  return drawn
}

export function staticDayBody(source: string): string | null {
  const { raw, body } = splitFrontmatter(source)
  if (raw !== null) {
    // Frontmatter itself is never drawn; only a cover or an icon is.
    const appearance = parseNoteAppearanceFromSource(source)
    if (appearance.icon !== null || appearance.coverSrc !== null) {
      return null
    }
  }
  const text = withoutPlainImages(body)
  if (text === null || UNSAFE.test(text) || detectConflictMarkers(body)) {
    return null
  }
  const embeds = parseBodyEmbeds(body)
  if (embeds.transclusions.length > 0 || embeds.bases.length > 0) {
    return null
  }
  return parsedBody(body)
}

/** Meowdown's cap on the height an image without a stored size is drawn at. */
const IMAGE_MAX_HEIGHT = 500

/**
 * The box the editor gives a loaded image (meowdown's
 * `applyImageDisplaySize`): the width its markdown sets, else the natural
 * size scaled down to `IMAGE_MAX_HEIGHT`, rounded up to a whole pixel, at the
 * picture's own ratio. Null for a picture without a size.
 */
export function editorImageSize(
  naturalWidth: number,
  naturalHeight: number,
  setWidth: number | null,
): { width: number; ratio: number } | null {
  const ratio = naturalWidth / naturalHeight
  if (!Number.isFinite(ratio) || ratio <= 0) {
    return null
  }
  const width = setWidth ?? Math.min(naturalHeight, IMAGE_MAX_HEIGHT) * ratio
  return { width: Math.ceil(width), ratio }
}

/**
 * One match is enough to keep the editor. Deliberately wide: a false match
 * costs one day its smooth scroll, a miss would make a row jump.
 */
const UNSAFE = new RegExp(
  [
    '^\\s*(?:```|~~~)', // code fences: collections, mermaid, highlighted code
    String.raw`\$\$`, // block math
    String.raw`^\s*\|`, // tables
    String.raw`^\s*>\s*\[!`, // callouts
    '<[a-zA-Z/!]', // raw HTML
    String.raw`\]\(assets/`, // attached files draw as pills
  ].join('|'),
  'm',
)

/**
 * `![alt](src "title")`, capturing the source: either `<in angle brackets>`
 * (spaces allowed) or bare, with one level of balanced parentheses, as in
 * `image (2).jpeg` written `image%20(2).jpeg`. Consume only the exact size
 * comment Meowdown writes on resize. Any other HTML still trips UNSAFE.
 */
const MARKDOWN_IMAGE =
  /!\[[^\]\n]*\]\(\s*(?:<([^<>\n]*)>|((?:[^()\s<>]|\([^()\s]*\))+))(?:\s+(?:"[^"\n]*"|'[^'\n]*'))?\s*\)(?:<!-- \{"width":[1-9]\d*,"height":[1-9]\d*\} -->)?/g
/** `![[target|size]]`, capturing what is inside. */
const WIKI_EMBED = /!\[\[([^\]\n]+)\]\]/g
const REMOTE = /^https?:\/\//i
/**
 * The body with every image both views draw the same way taken out, so the
 * rules above only judge the writing around them: a markdown image of an
 * image file or of anything remote (a picture, or an X post or YouTube video,
 * which both views draw with meowdown's same post card element), or a wiki
 * embed of an image file. Null when a `![` is anything else: a note or file
 * embed, or a shape this does not recognize.
 */
function withoutPlainImages(body: string): string | null {
  if (!body.includes('![')) {
    return body
  }
  let plain = true
  const text = body
    .replaceAll(WIKI_EMBED, (_match, inner: string) => {
      const target = inner.split(/[|#]/)[0] ?? ''
      plain &&= wikiEmbedKind(target.trim()) === 'image'
      return ''
    })
    .replaceAll(MARKDOWN_IMAGE, (_match, angled?: string, bare?: string) => {
      const src = (angled ?? bare ?? '').trim()
      plain &&= REMOTE.test(src) || wikiEmbedKind(src) === 'image'
      return ''
    })
  return plain && !text.includes('![') ? text : null
}

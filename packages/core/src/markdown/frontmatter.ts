import { Document, isMap, isNode, parse as parseYaml, parseDocument } from 'yaml'
import { frontmatterSchema, type Frontmatter } from './model'

/**
 * YAML frontmatter handling (Plan 03). Markdown is the source of truth and files
 * may be edited outside Kore, so parsing is **tolerant**: broken or non-object
 * YAML degrades to "no frontmatter" + a warning, never an unreadable note. The
 * known subset is typed via {@link frontmatterSchema}; unknown keys pass through.
 */

/** Result of carving a leading `---` block off the source. */
export interface FrontmatterSplit {
  /** YAML text between the fences, or `null` when there's no frontmatter block. */
  raw: string | null
  /** Everything after the closing fence (the markdown body). */
  body: string
  /** Character offset of `body` within the original source. */
  bodyOffset: number
}

const OPEN_FENCE = /^---[ \t]*\r?\n/
/** A closing `---` line: at the block start (empty frontmatter) or after a newline. */
const CLOSE_FENCE = /(?:^|\r?\n)---[ \t]*(?:\r?\n|$)/

/** Carve a leading YAML frontmatter block off `source`, preserving offsets. */
export function splitFrontmatter(source: string): FrontmatterSplit {
  const open = OPEN_FENCE.exec(source)
  if (!open || open.index !== 0) {
    return { raw: null, body: source, bodyOffset: 0 }
  }
  const afterOpen = open[0].length
  const rest = source.slice(afterOpen)
  const close = CLOSE_FENCE.exec(rest)
  if (!close) {
    // Unterminated fence — treat the whole file as body (tolerant).
    return { raw: null, body: source, bodyOffset: 0 }
  }
  const raw = rest.slice(0, close.index)
  const bodyOffset = afterOpen + close.index + close[0].length
  return { raw, body: source.slice(bodyOffset), bodyOffset }
}

/** Parsed frontmatter plus an optional non-fatal warning. */
export interface ParsedFrontmatter {
  data: Frontmatter
  warning?: string
}

function emptyFrontmatter(): Frontmatter {
  return frontmatterSchema.parse({})
}

function errorMessage(value: unknown): string {
  return value instanceof Error ? value.message : String(value)
}

/** A top-level `private:` or `sensitivity:` line (any case), and its value. */
const PRIVACY_LINE = /^(private|sensitivity)[ \t]*:(.*)$/gim

/**
 * Defaults for frontmatter that doesn't parse, except privacy, which fails
 * closed: a top-level `private: true` (or `sensitivity: private`) line still
 * makes the note private, so one stray colon elsewhere in the block (an
 * unquoted `title: Plan: v2`) can never send it to Kore Cloud or an agent.
 */
function privacyOfUnreadable(raw: string): Frontmatter {
  const flags: Record<string, unknown> = {}
  for (const [, key = '', value = ''] of raw.matchAll(PRIVACY_LINE)) {
    let read: unknown = value.trim()
    try {
      read = parseYaml(value)
    } catch {
      // Not a YAML scalar on its own: the raw words are judged instead.
    }
    // Any line that marks it private wins over one that doesn't.
    if (!frontmatterSchema.parse(flags).private) {
      flags[key.toLowerCase()] = read
    }
  }
  return frontmatterSchema.parse(flags)
}

/**
 * Parse the YAML text from {@link splitFrontmatter}. Never throws: malformed or
 * non-mapping YAML yields defaults + a warning so the note stays readable.
 */
export function parseFrontmatter(raw: string | null): ParsedFrontmatter {
  if (raw === null || raw.trim() === '') {
    return { data: emptyFrontmatter() }
  }
  let loaded: unknown
  try {
    loaded = parseYaml(raw)
  } catch (err) {
    return {
      data: privacyOfUnreadable(raw),
      warning: `invalid YAML frontmatter: ${errorMessage(err)}`,
    }
  }
  if (loaded === null || typeof loaded !== 'object' || Array.isArray(loaded)) {
    return { data: privacyOfUnreadable(raw), warning: 'frontmatter is not a mapping; ignored' }
  }
  // The schema is built to tolerate bad known fields (`.catch`) and preserve
  // unknown keys (`.passthrough`), so this won't throw for an object input.
  return { data: frontmatterSchema.parse(loaded) }
}

/** A note's frontmatter can't be changed, because it is not YAML a parser can read whole. */
export class InvalidFrontmatterError extends Error {
  constructor(problem: string) {
    super(`refusing to update invalid YAML frontmatter: ${problem}`)
    this.name = 'InvalidFrontmatterError'
  }
}

/**
 * Apply `patch` to a note's frontmatter, returning the new source. Minimal-diff:
 * the body is preserved byte-for-byte and only the frontmatter region is
 * rewritten via the YAML `Document` API, which keeps key order, comments, and
 * unknown keys. A `undefined` value deletes the key. Creates a block if none
 * exists (and the patch sets something), and removes the block entirely when
 * deleting its last key — a note whose only metadata was a toggled flag returns
 * to having no frontmatter at all, not an empty `---` husk.
 */
export function upsertFrontmatter(source: string, patch: Record<string, unknown>): string {
  // An empty patch is a no-op — never re-serialize (which could disturb comments,
  // spacing, or key order in an existing block).
  if (Object.keys(patch).length === 0) {
    return source
  }

  const { raw, body } = splitFrontmatter(source)

  if (raw === null) {
    // Deletions of keys that were never there can't create a block.
    const defined = Object.fromEntries(
      Object.entries(patch).filter(([, value]) => value !== undefined),
    )
    if (Object.keys(defined).length === 0) {
      return source
    }
    const doc = new Document(defined)
    return `---\n${ensureTrailingNewline(String(doc))}---\n${source}`
  }

  const doc = parseDocument(raw)
  // Reading tolerates malformed YAML (it degrades to a warning), but *writing*
  // must not: re-serializing a partial parse would drop the bytes the parser
  // couldn't model. Refuse rather than silently corrupt the note's frontmatter.
  if (doc.errors.length > 0) {
    throw new InvalidFrontmatterError(doc.errors[0]!.message)
  }
  // A key whose stored value already equals the patch is left as written, so
  // a save that changes nothing keeps every byte (flow maps, quoting, spacing
  // another app chose), and a patch that changes nothing returns the source.
  let changed = false
  for (const [key, value] of Object.entries(patch)) {
    if (value === undefined) {
      if (doc.has(key)) {
        doc.delete(key)
        changed = true
      }
    } else if (!doc.has(key) || !sameYamlValue(toPlain(doc.get(key, true)), value)) {
      doc.set(key, value)
      changed = true
    }
  }
  if (!changed) {
    return source
  }
  if (isEmptyDocument(doc)) {
    return body
  }
  return `---\n${ensureTrailingNewline(String(doc))}---\n${body}`
}

/**
 * True when the patched document holds nothing worth a block: no keys and no
 * document-level comments (a commented block is kept — dropping it would lose
 * bytes the user wrote).
 */
function isEmptyDocument(doc: Document): boolean {
  const noKeys = doc.contents === null || (isMap(doc.contents) && doc.contents.items.length === 0)
  return noKeys && doc.commentBefore == null && doc.comment == null
}

/** A parsed YAML node (or scalar) as plain JS, for comparing with a patch value. */
function toPlain(node: unknown): unknown {
  return isNode(node) ? node.toJSON() : node
}

/**
 * Structural equality of a stored YAML value and a patch value: same scalars,
 * same list order, same map entries in any key order (key order alone is no
 * reason to rewrite what the user or another app wrote).
 */
function sameYamlValue(a: unknown, b: unknown): boolean {
  if (a === b) {
    return true
  }
  if (Array.isArray(a) || Array.isArray(b)) {
    return (
      Array.isArray(a) &&
      Array.isArray(b) &&
      a.length === b.length &&
      a.every((item, index) => sameYamlValue(item, b[index]))
    )
  }
  if (isPlainRecord(a) && isPlainRecord(b)) {
    const keys = Object.keys(a).filter((key) => a[key] !== undefined)
    const otherKeys = Object.keys(b).filter((key) => b[key] !== undefined)
    return (
      keys.length === otherKeys.length &&
      keys.every((key) => Object.hasOwn(b, key) && sameYamlValue(a[key], b[key]))
    )
  }
  return false
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return (
    value !== null && typeof value === 'object' && Object.getPrototypeOf(value) === Object.prototype
  )
}

/** Guard against a YAML serializer that omits the trailing newline before `---`. */
function ensureTrailingNewline(text: string): string {
  return text.endsWith('\n') ? text : `${text}\n`
}

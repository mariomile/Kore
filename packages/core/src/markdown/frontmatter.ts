import { Document, isNode, parse as parseYaml, parseDocument } from 'yaml'
import { frontmatterSchema, type Frontmatter } from './model'
import { withChanges, yamlLines } from './yaml-lines'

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
  /** Every key as the YAML has it, a value `data` can't take included; empty when it doesn't parse. */
  written: Readonly<Record<string, unknown>>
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
    return { data: emptyFrontmatter(), written: {} }
  }
  let loaded: unknown
  try {
    loaded = parseYaml(raw)
  } catch (err) {
    return {
      data: privacyOfUnreadable(raw),
      written: {},
      warning: `invalid YAML frontmatter: ${errorMessage(err)}`,
    }
  }
  if (loaded === null || typeof loaded !== 'object' || Array.isArray(loaded)) {
    return {
      data: privacyOfUnreadable(raw),
      written: {},
      warning: 'frontmatter is not a mapping; ignored',
    }
  }
  // The schema is built to tolerate bad known fields (`.catch`) and preserve
  // unknown keys (`.passthrough`), so this won't throw for an object input.
  return { data: frontmatterSchema.parse(loaded), written: { ...loaded } }
}

/** A note's frontmatter can't be changed, because it is not YAML a parser can read whole. */
export class InvalidFrontmatterError extends Error {
  constructor(problem: string) {
    super(`refusing to update invalid YAML frontmatter: ${problem}`)
    this.name = 'InvalidFrontmatterError'
  }
}

/** A byte-order mark in front of a fence: the block after it is read by no Kore app. */
const MARKED_FENCE = /^\u{FEFF}---[ \t]*\r?\n/u

/**
 * Apply `patch` to a note's frontmatter, returning the new source. Only the
 * lines of the keys that change are written: the body and every other key keep
 * their bytes, so a phone number `0551234` never comes back as `551234`. A
 * `undefined` value deletes the key. Creates a block if none exists (and the
 * patch sets something), and removes the block entirely when deleting its last
 * key: a note whose only metadata was a toggled flag returns to having no
 * frontmatter at all, not an empty `---` husk.
 */
export function upsertFrontmatter(source: string, patch: Record<string, unknown>): string {
  // Nothing to change is no reason to judge the block that is there.
  if (Object.keys(patch).length === 0) {
    return source
  }
  const { raw, body } = splitFrontmatter(source)
  const lineEnd = /\r?\n/.exec(source)?.[0] ?? '\n'
  if (raw === null) {
    // Deletions of keys that were never there can't create a block.
    const defined = Object.fromEntries(
      Object.entries(patch).filter(([, value]) => value !== undefined),
    )
    if (Object.keys(defined).length === 0) {
      return source
    }
    if (MARKED_FENCE.test(source)) {
      // A second block on top would turn the one below into text.
      throw new InvalidFrontmatterError('a byte-order mark comes before it')
    }
    return `---${lineEnd}${yamlLines(new Document(defined), lineEnd)}---${lineEnd}${source}`
  }

  const doc = parseDocument(raw)
  // Reading tolerates malformed YAML (it degrades to a warning), but *writing*
  // must not: what the parser couldn't model has no lines to leave alone.
  // Refuse rather than silently corrupt the note's frontmatter.
  if (doc.errors.length > 0) {
    throw new InvalidFrontmatterError(doc.errors[0]!.message)
  }
  // A key whose stored value already equals the patch is left as written.
  const changed = Object.entries(patch).filter(([key, value]) =>
    value === undefined
      ? doc.has(key)
      : !doc.has(key) || !sameYamlValue(toPlain(doc.get(key, true)), value),
  )
  if (changed.length === 0) {
    return source
  }
  const opening = OPEN_FENCE.exec(source)?.[0] ?? ''
  const closing = source.slice(opening.length + raw.length).replace(/^\r?\n/, '')
  const block = withChanges(doc, raw, changed, lineEnd)
  if (block.trim() === '') {
    return body
  }
  try {
    parseYaml(block)
  } catch (error) {
    // An alias, say, whose anchor went with a key.
    throw new InvalidFrontmatterError(errorMessage(error))
  }
  return `${opening}${block}${closing}`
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

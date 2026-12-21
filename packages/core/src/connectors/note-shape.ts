import { parse as parseYaml } from 'yaml'
import { KoreError } from '../errors'
import { wikilinkTarget } from '../markdown/block-ids'
import { splitFrontmatter, upsertFrontmatter } from '../markdown/frontmatter'

/**
 * How a connector's notes look, as each user shapes them (Mario,
 * 2026-12-21: "impostazioni che permettono di modificare e plasmare come
 * vogliamo gestire tutti i connettori"): which of the source's fields become
 * properties and under which key, and which body sections the note holds in
 * which order. The connector says what it offers ({@link NoteShapeSpec});
 * the user's choice is a {@link NoteShape}. The defaults are the notes the
 * connector wrote before there was a choice, so a user who changes nothing
 * gets exactly those.
 */

/** What one connector offers to shape. */
export interface NoteShapeSpec {
  /**
   * The frontmatter key of the source's id. Always written and never
   * renamed: it is how a later run finds the note again.
   */
  readonly idKey: string
  /** The fields that may become properties, in the order they are written. */
  readonly properties: readonly { readonly key: string; readonly label: string }[]
  /** The body's sections, in their default order, and whether each is on by default. */
  readonly sections: readonly {
    readonly id: string
    readonly label: string
    readonly on: boolean
  }[]
}

/** One body section in the user's order. */
export interface NoteShapeSection {
  readonly id: string
  readonly on: boolean
}

/** The user's choice: plain JSON, stored with the connector's settings. */
export interface NoteShape {
  /** Each field's property key, or `false` when it is not written; every spec field is here. */
  readonly properties: Readonly<Record<string, string | false>>
  /** Every spec section, in the user's order. */
  readonly body: readonly NoteShapeSection[]
}

/** Keys the engine writes itself, which no field may take. */
const RESERVED_KEYS = new Set(['tags', 'title', 'aliases'])

/** A property key a user may type: what YAML and Kore's property panel take without quoting. */
const KEY_RE = /^[a-z_][\w-]*$/i

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/** The sections in `order` first (known ones, once each), then the rest in spec order. */
function orderedBody(spec: NoteShapeSpec, order: readonly NoteShapeSection[]): NoteShapeSection[] {
  const known = new Set(spec.sections.map((section) => section.id))
  const seen = new Set<string>()
  const body: NoteShapeSection[] = []
  for (const section of order) {
    if (known.has(section.id) && !seen.has(section.id)) {
      seen.add(section.id)
      body.push({ id: section.id, on: section.on })
    }
  }
  for (const section of spec.sections) {
    if (!seen.has(section.id)) {
      body.push({ id: section.id, on: section.on })
    }
  }
  return body
}

/**
 * The connector's default shape, with `stored` (a shape saved earlier, as
 * read back from storage) laid over it: fields and sections the connector no
 * longer offers are dropped, new ones join with their defaults. Malformed
 * parts of `stored` are ignored.
 */
export function defaultNoteShape(spec: NoteShapeSpec, stored?: unknown): NoteShape {
  const saved = isRecord(stored) ? stored : {}
  const savedProperties = isRecord(saved.properties) ? saved.properties : {}
  const properties: Record<string, string | false> = {}
  for (const { key } of spec.properties) {
    const value = savedProperties[key]
    properties[key] =
      value === false || (typeof value === 'string' && KEY_RE.test(value)) ? value : key
  }
  const savedBody = Array.isArray(saved.body)
    ? saved.body.flatMap((section: unknown) =>
        isRecord(section) && typeof section.id === 'string' && typeof section.on === 'boolean'
          ? [{ id: section.id, on: section.on }]
          : [],
      )
    : []
  return { properties, body: orderedBody(spec, savedBody) }
}

/**
 * `patch` (`{ properties?: { field: key | false }, body?: [{ id, on }] }`, as
 * the apps send it) laid over `current`. Throws a `parse` error naming the
 * first value it can't take: an unknown field or section, a key YAML would
 * need quoting for, one the engine keeps for itself, or two fields under one
 * key.
 */
export function applyNoteShapePatch(
  spec: NoteShapeSpec,
  current: NoteShape,
  patch: Record<string, unknown>,
): NoteShape {
  const properties = { ...current.properties }
  if (patch.properties !== undefined) {
    if (!isRecord(patch.properties)) {
      throw new KoreError('parse', 'properties must be an object')
    }
    for (const [field, value] of Object.entries(patch.properties)) {
      if (!(field in properties)) {
        throw new KoreError('parse', `"${field}" is not a field this app writes`)
      }
      if (value !== false && (typeof value !== 'string' || !KEY_RE.test(value.trim()))) {
        throw new KoreError('parse', `"${String(value)}" can’t be a property name`)
      }
      properties[field] = value === false ? false : value.trim()
    }
  }
  const keys = Object.values(properties).filter((key): key is string => key !== false)
  for (const key of keys) {
    if (RESERVED_KEYS.has(key) || key === spec.idKey) {
      throw new KoreError('parse', `"${key}" is kept by Kore and can’t be a property name here`)
    }
  }
  if (new Set(keys).size !== keys.length) {
    throw new KoreError('parse', 'Two properties can’t share one name')
  }
  let body = current.body
  if (patch.body !== undefined) {
    if (!Array.isArray(patch.body)) {
      throw new KoreError('parse', 'body must be a list of sections')
    }
    const known = new Set(spec.sections.map((section) => section.id))
    const seen = new Set<string>()
    const order = patch.body.map((section: unknown) => {
      if (!isRecord(section) || typeof section.id !== 'string' || typeof section.on !== 'boolean') {
        throw new KoreError('parse', 'Each body section needs an id and on')
      }
      if (!known.has(section.id)) {
        throw new KoreError('parse', `"${section.id}" is not a section this app writes`)
      }
      if (seen.has(section.id)) {
        throw new KoreError('parse', `The section "${section.id}" is listed twice`)
      }
      seen.add(section.id)
      return { id: section.id, on: section.on }
    })
    body = orderedBody(spec, order)
  }
  return { properties, body }
}

/**
 * The note's properties from the source's `values`: each field under the
 * user's key, in spec order, fields turned off left out. A value that is
 * `undefined` stays `undefined` (the frontmatter writer drops it).
 */
export function shapeNoteProperties(
  spec: NoteShapeSpec,
  shape: NoteShape,
  values: Readonly<Record<string, unknown>>,
): Record<string, unknown> {
  const out: Record<string, unknown> = {}
  for (const { key } of spec.properties) {
    const target = shape.properties[key] ?? key
    if (target !== false) {
      out[target] = values[key]
    }
  }
  return out
}

/** The key `field` is written under, or `null` when the user turned it off. */
export function shapedPropertyKey(shape: NoteShape, field: string): string | null {
  const key = shape.properties[field] ?? field
  return key === false ? null : key
}

/**
 * A type page's columns (or sorts) as the user shaped the notes: a field
 * turned off loses its column, a renamed one is listed under its new key.
 */
export function shapeTypeColumns<Column extends { readonly key: string }>(
  shape: NoteShape,
  columns: readonly Column[],
): Column[] {
  return columns.flatMap((column) => {
    const key = shapedPropertyKey(shape, column.key)
    return key === null ? [] : [{ ...column, key }]
  })
}

/** Whether the section `id` is in the user's notes. */
export function shapeHasSection(shape: NoteShape, id: string): boolean {
  return shape.body.some((section) => section.id === id && section.on)
}

/**
 * The body from the source's rendered `parts`, by section id: the sections
 * that are on, in the user's order, blank-line separated. A section with no
 * text (no cover for this book) is skipped.
 */
export function shapeNoteBody(
  shape: NoteShape,
  parts: Readonly<Record<string, string | undefined>>,
): string {
  return shape.body
    .flatMap((section) => {
      const text = section.on ? parts[section.id]?.trim() : undefined
      return text ? [text] : []
    })
    .join('\n\n')
}

/** A property value as a pattern field: text, a `[[link]]` as the name it links to. */
export function propertyText(value: unknown): string {
  if (typeof value !== 'string' && typeof value !== 'number') {
    return ''
  }
  const text = String(value).trim()
  const link = /^\[\[(.+)\]\]$/.exec(text)?.[1]
  return link === undefined ? text : (wikilinkTarget(link).split('/').pop() ?? '')
}

/** How a connector's notes look: the shape, the type tag and the extra tags. */
export interface NoteLook extends NoteShape {
  readonly type: string
  readonly tags: readonly string[]
}

/** The note's tags with `from`'s type and extra tags swapped for `to`'s, the user's own kept in place. */
function reshapedTags(tags: readonly string[], from: NoteLook, to: NoteLook): string[] {
  const dropped = new Set(from.tags.filter((tag) => !to.tags.includes(tag)))
  const next = tags.flatMap((tag) =>
    tag === from.type ? [to.type] : dropped.has(tag) ? [] : [tag],
  )
  if (!next.includes(to.type)) {
    next.unshift(to.type)
  }
  return [...new Set([...next, ...to.tags])]
}

/**
 * A note the connector wrote under `from`, rewritten as `to` would have
 * written it, for "Apply to N notes" (Mario, 2026-12-21: settings apply to
 * new notes, and a button updates the old ones, never their text): the type
 * and extra tags swapped, properties renamed or dropped. The body is never
 * touched, nor a property the user added. A property `from` didn't write
 * can't be filled in here (only the source knows it). Frontmatter that
 * doesn't read as a mapping is left as it is (the note can still move).
 * When a new key is already taken by something else in the note, the
 * rewrite is refused: `null`.
 */
export function reshapeNoteFrontmatter(
  source: string,
  spec: NoteShapeSpec,
  from: NoteLook,
  to: NoteLook,
): string | null {
  const { raw } = splitFrontmatter(source)
  let data: unknown
  try {
    data = raw === null ? {} : (parseYaml(raw) ?? {})
  } catch {
    return source
  }
  if (!isRecord(data)) {
    return source
  }
  const moves = spec.properties.flatMap(({ key }) => {
    const was = from.properties[key] ?? key
    const now = to.properties[key] ?? key
    return was === now || was === false || !(was in data) ? [] : [{ was, now }]
  })
  // A key this rewrite moves away is free for another field to take.
  const vacated = new Set(moves.map((move) => move.was))
  const patch: Record<string, unknown> = {}
  for (const { was } of moves) {
    patch[was] = undefined
  }
  for (const { was, now } of moves) {
    if (now === false) {
      continue
    }
    if (now in data && !vacated.has(now)) {
      return null
    }
    patch[now] = data[was]
  }
  const tags = Array.isArray(data.tags)
    ? data.tags.map(String)
    : typeof data.tags === 'string'
      ? [data.tags]
      : []
  return upsertFrontmatter(source, { tags: reshapedTags(tags, from, to), ...patch })
}

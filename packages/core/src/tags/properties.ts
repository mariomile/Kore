import { COLLECTION_DEFINITION_MARKER_KEY } from './collection-definition'
import { RESERVED_FRONTMATTER_KEYS } from './tag-type'
import type { Frontmatter } from '../markdown'

/**
 * Generic frontmatter-property extraction for the `note_properties`
 * projection (TDR 0005). Every non-reserved scalar (or array-of-scalars)
 * frontmatter key of every note is indexed, regardless of any tag schema —
 * the index must never depend on schema state, or a definition edit would
 * silently require re-indexing every note that carries the tag.
 */

/** How a property value is stored in `note_properties.value_type`. */
export type IndexedPropertyValueType = 'string' | 'number' | 'boolean' | 'list'

/** One `note_properties` row: a canonical string form plus a numeric sort key. */
export interface IndexedProperty {
  /** Frontmatter key, verbatim. */
  key: string
  /** Canonical string form (JSON array text for lists). */
  value: string
  valueType: IndexedPropertyValueType
  /** Numeric sort key, set only for `number` values. */
  valueNumber: number | null
}

/** A value of its own, no list or map. */
export type Scalar = string | number | boolean

/** Whether YAML's `value` is one the index keeps. */
export function isScalar(value: unknown): value is Scalar {
  return (
    typeof value === 'string' ||
    (typeof value === 'number' && Number.isFinite(value)) ||
    typeof value === 'boolean'
  )
}

/**
 * One frontmatter value as its `note_properties` row, or `null` when the
 * index skips it: objects, nested arrays, nulls, empty lists, and
 * non-finite numbers — storage is honest YAML, and typing beyond
 * scalar/list is the schema's job at display time (a date-shaped string
 * stays a string). Reserved keys are the caller's to filter.
 */
export function indexedPropertyValue(key: string, value: unknown): IndexedProperty | null {
  if (isScalar(value)) {
    return {
      key,
      value: String(value),
      valueType: typeof value as 'string' | 'number' | 'boolean',
      valueNumber: typeof value === 'number' ? value : null,
    }
  }
  if (Array.isArray(value) && value.length > 0 && value.every(isScalar)) {
    return { key, value: JSON.stringify(value.map(String)), valueType: 'list', valueNumber: null }
  }
  return null
}

/** Whether `key` is Kore-owned and stays out of `note_properties`. */
export function isUnindexedPropertyKey(key: string): boolean {
  // The collection marker is Kore-owned and cannot be edited as a generic
  // property, but its real scalar value stays in this existing projection
  // so definitions can be discovered without reading every note.
  return RESERVED_FRONTMATTER_KEYS.has(key) && key !== COLLECTION_DEFINITION_MARKER_KEY
}

/** Flatten a note's frontmatter into `note_properties` rows ({@link indexedPropertyValue}). */
export function extractNoteProperties(frontmatter: Frontmatter): IndexedProperty[] {
  const properties: IndexedProperty[] = []
  for (const [key, value] of Object.entries(frontmatter)) {
    if (isUnindexedPropertyKey(key)) {
      continue
    }
    const indexed = indexedPropertyValue(key, value)
    if (indexed !== null) {
      properties.push(indexed)
    }
  }
  return properties
}

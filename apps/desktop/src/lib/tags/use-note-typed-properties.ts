import { useCallback, useEffect, useMemo, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import {
  deriveCollectionPropertySchema,
  evaluateFormula,
  foldTag,
  getNote,
  getNoteProperties,
  isPanelHiddenLooseKey,
  listTagsOnNote,
  localCalendarDate,
  tagNameForDefinitionPath,
  type CollectionValue,
  type NoteTagEntry,
  type TagProperty,
  type TagTypeEntry,
} from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

/** A note's fields: tag declarations first, then note-owned loose values. */
export interface NoteTypedProperties {
  /** Every tag the note carries, in key order. Empty until they load. */
  tags: NoteTagEntry[]
  /** The subset of {@link tags} whose definition declares a schema. */
  tagTypes: TagTypeEntry[]
  /** Tag-declared fields followed by inferred note-owned fields. */
  properties: TagProperty[]
  values: Record<string, CollectionValue> | undefined
  /**
   * The tag (display casing) whose schema declares the field under `key`, or
   * `null` for a note-owned loose field. The first declaring tag wins, the
   * same rule that picks the field's definition.
   */
  ownerTagOf: (key: string) => string | null
}

// The two reads behind a note's fields, shared with
// `useNoteTypedPropertiesPending` so both name the same cache entries.
function noteTagsQuery(root: string | undefined, path: string, enabled: boolean) {
  return {
    queryKey: [INDEX_QUERY_SCOPE, root, 'note-tags', path],
    queryFn: () => listTagsOnNote(path),
    enabled,
  }
}

function noteValuesQuery(root: string | undefined, path: string, enabled: boolean) {
  return {
    queryKey: [INDEX_QUERY_SCOPE, root, 'note-properties', path],
    queryFn: () => getNoteProperties(path),
    enabled,
  }
}

/**
 * The longest a note waits for its fields before showing without them. The
 * index answers well inside it; a busy index (a first launch still indexing)
 * must not hold the note back.
 */
const FIELDS_WAIT_MS = 250

/**
 * Whether a note's fields are still on their way, so the pane can draw its
 * title, fields and body in one frame instead of the fields pushing the body
 * down after it has appeared. False once they load, or after
 * {@link FIELDS_WAIT_MS}.
 */
export function useNoteTypedPropertiesPending(path: string, wanted: boolean): boolean {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const enabled = wanted && bridgeReady && graph !== null
  const tags = useQuery(noteTagsQuery(graph?.root, path, enabled))
  const values = useQuery(noteValuesQuery(graph?.root, path, enabled))
  const pending = enabled && (tags.isPending || values.isPending)
  const [waitedFor, setWaitedFor] = useState<string | null>(null)
  useEffect(() => {
    if (!pending) return
    const timer = window.setTimeout(() => setWaitedFor(path), FIELDS_WAIT_MS)
    return () => window.clearTimeout(timer)
  }, [pending, path])
  return pending && waitedFor !== path
}

/**
 * The properties a note carries (TDR 0005), shared by every surface
 * that renders a note as a row — the context rail's Properties section and
 * the properties header above the note body (Plan 29 N1).
 *
 * The union of the note's tag schemas comes back in tag-key order, then
 * property order; a key two tags declare renders once (the first declaration
 * wins). Stored frontmatter keys no schema claims follow as note-owned fields,
 * so a reusable collection can add a property without turning it into a type.
 */
export function useNoteTypedProperties(path: string): NoteTypedProperties {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const enabled = bridgeReady && graph !== null

  const { data: tags } = useQuery(noteTagsQuery(graph?.root, path, enabled))
  // One read serves both: the Type row lists every tag, the property union
  // only the ones a definition gave a schema.
  const tagTypes = useMemo(
    () =>
      (tags ?? []).flatMap<TagTypeEntry>((entry) =>
        entry.type === null || entry.definitionPath === null
          ? []
          : [
              {
                tagKey: entry.tagKey,
                notePath: entry.definitionPath,
                type: entry.type,
              },
            ],
      ),
    [tags],
  )
  const { data: values } = useQuery(noteValuesQuery(graph?.root, path, enabled))

  // A loose `up:` stays in the file but not in the panel (folders and tags
  // organize notes); a key a schema declares is always listed.
  const properties = useMemo(() => {
    return deriveCollectionPropertySchema(
      tagTypes,
      values === undefined ? [] : [{ properties: values }],
    )
      .fields.filter((field) => field.declaredBy.length > 0 || !isPanelHiddenLooseKey(field.key))
      .map((field) => field.property)
  }, [tagTypes, values])

  // The `updated` fields are a view over the index's mtime, exactly like the
  // collection rows' cells (attachTimestampColumns) — never a stored value.
  // Fetched only when the schema union actually declares one (same query key
  // as `useNoteRowState`, so a mounted row consumer shares the cache).
  const wantsMtime = properties.some((property) => property.type === 'updated')
  const { data: row } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'note', path],
    queryFn: async () => (await getNote(path)) ?? null,
    enabled: enabled && wantsMtime,
  })
  const mtime = row?.mtime ?? 0

  const overlaid = useMemo(() => {
    const derived = properties.some(
      (property) => property.type === 'updated' || property.type === 'formula',
    )
    if (values === undefined || !derived) {
      return values
    }
    const next = { ...values }
    for (const property of properties) {
      if (property.type !== 'updated') {
        continue
      }
      if (mtime > 0) {
        next[property.key] = {
          value: localCalendarDate(new Date(mtime)),
          valueType: 'string',
          valueNumber: null,
        }
      } else {
        delete next[property.key]
      }
    }
    // Formulas read the same snapshot the collection rows do — the stored
    // values plus the mtime overlay above, never each other.
    const snapshot = { ...next }
    for (const property of properties) {
      const expression = property.type === 'formula' ? property.formula?.expression : undefined
      if (expression === undefined) {
        continue
      }
      const result = evaluateFormula(expression, snapshot)
      if ('error' in result) {
        next[property.key] = {
          value: `#ERROR (${result.error})`,
          valueType: 'string',
          valueNumber: null,
        }
      } else if (result.text === '' && result.number === null) {
        delete next[property.key]
      } else {
        next[property.key] = {
          value: result.text,
          valueType: result.number === null ? 'string' : 'number',
          valueNumber: result.number,
        }
      }
    }
    return next
  }, [values, properties, mtime])

  const ownerTagOf = useCallback(
    (key: string): string | null => {
      const owner = (tags ?? []).find((entry) =>
        entry.type?.properties.some((property) => property.key === key),
      )
      if (owner === undefined) {
        return null
      }
      // Sub-tags without their own definition inherit properties from an
      // ancestor `tags/<ancestor>.md`: return that defining tag so in-place
      // schema edits write to the real definition instead of no-oping.
      if (owner.definitionPath !== null) {
        const definedTag = tagNameForDefinitionPath(owner.definitionPath)
        if (definedTag !== null && foldTag(definedTag) !== owner.tagKey) {
          return definedTag
        }
      }
      return owner.tag
    },
    [tags],
  )

  return { tags: tags ?? [], tagTypes, properties, values: overlaid, ownerTagOf }
}

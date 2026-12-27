import { tagCovers } from '@kore/core/markdown/keys'
import { meets } from '@kore/core/tags/property-test'
import { isOfType, type TypeDefinitions, typeKey } from '@kore/core/tags/type-contract'
import { withMembership } from './field-links'
import type { FoundNote, SearchRequest } from './note-finder'
import { readFrontmatter } from './note-names'
import type { NoteStore } from './store'

/** What the words of a note only hint at: the tags, the type and the values it has. */

/** Whether `request` asks for something only the notes themselves tell. */
export function asksOfNotes({ types, tags, properties }: SearchRequest): boolean {
  return [types, tags.flat(), properties].some((names) => names.length > 0)
}

/** Whether one of `tags`, separated by spaces, is one of `wanted` or under it. */
function hasTag(tags: string, wanted: readonly string[]): boolean {
  const keys = wanted.map(typeKey)
  return tags
    .split(' ')
    .map(typeKey)
    .some((tag) => keys.some((key) => tagCovers(key, tag)))
}

/** Those of `notes` with the tags, the type and the properties `request` asks for. */
export async function keepAsked(
  store: NoteStore,
  types: TypeDefinitions,
  notes: readonly FoundNote[],
  request: SearchRequest,
): Promise<ReadonlySet<FoundNote>> {
  const groups = request.tags.filter((tags) => tags.length > 0)
  const held = notes.filter(
    (note) =>
      groups.every((tags) => hasTag(note.tags, tags)) &&
      (request.properties.length === 0 || meets(readFrontmatter(note).written, request.properties)),
  )
  if (request.types.length === 0) {
    return new Set(held)
  }
  // A note is of a type its tags say it is; one it only mentions says nothing.
  const typed = await withMembership(store, types, held, request.types)
  return new Set(
    held.filter((_, index) =>
      typed[index]?.tags.some((tag) => request.types.some((type) => isOfType(types, tag, type))),
    ),
  )
}

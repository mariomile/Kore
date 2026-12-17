import { isTemplatePath } from '@kore/core'
import { isMobileSurface } from '@/lib/platform-surface'
import {
  useNoteTypedProperties,
  type NoteTypedProperties,
} from '@/lib/tags/use-note-typed-properties'

/**
 * What a note's fields header shows: nothing (a template, a phone's plain
 * note), only "Add a tag" (a note with no tags and no properties), or the
 * Type and property rows. One rule for the header that draws them and the
 * editor that makes room for them.
 */
export type NotePropertiesShown = 'none' | 'bare' | 'fields'

export function notePropertiesShown(
  path: string,
  { tags, properties }: Pick<NoteTypedProperties, 'tags' | 'properties'>,
): NotePropertiesShown {
  if (isTemplatePath(path)) {
    return 'none'
  }
  if (tags.length === 0 && properties.length === 0) {
    // On a phone a plain note stays a clean sheet (title + body).
    return isMobileSurface() ? 'none' : 'bare'
  }
  return 'fields'
}

export function useNotePropertiesShown(path: string): NotePropertiesShown {
  return notePropertiesShown(path, useNoteTypedProperties(path))
}

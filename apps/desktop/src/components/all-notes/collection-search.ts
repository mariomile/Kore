import type { CollectionEntry, TagType } from '@kore/core'
import { readCellValue } from './collection-cell'

/**
 * The table's search box, Mac and iPhone: a row stays when every word of
 * `query` appears (case- and accent-blind) in its title or in one of its
 * property cells as shown. An empty search keeps every row.
 */
export function searchCollectionEntries(
  type: TagType,
  entries: readonly CollectionEntry[],
  query: string,
): CollectionEntry[] {
  const words = query
    .toLowerCase()
    .split(/\s+/)
    .filter((word) => word !== '')
  if (words.length === 0) {
    return [...entries]
  }
  return entries.filter((entry) => {
    const haystack = [
      entry.title,
      ...type.properties.map(
        (property) => readCellValue(property, entry.properties[property.key]).text,
      ),
    ].join('\n')
    const folded = foldForSearch(haystack)
    return words.every((word) => folded.includes(word))
  })
}

function foldForSearch(text: string): string {
  return text
    .normalize('NFD')
    .replaceAll(/\p{Diacritic}/gu, '')
    .toLocaleLowerCase()
}

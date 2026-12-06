import type { AllNotesSort } from '../settings/schema-collections'
import { htmlDisplayName } from '../html/html-file'
import type { LooseFile } from './loose-files'
import { sortNoteList, type OpenedAtByPath, type SortableNoteRow } from './note-list-sort'

/** What a note needs for {@link mergeFolderItems}: its title comes from `titleOf`. */
type MergeableNote = Pick<SortableNoteRow, 'path' | 'mtime' | 'isPinned'>

/** One entry of a folder page: a note, or a loose file beside it. */
export type FolderItem<T extends MergeableNote> =
  | { readonly kind: 'note'; readonly path: string; readonly note: T }
  | { readonly kind: 'file'; readonly path: string; readonly file: LooseFile }

/**
 * The name a loose file is sorted and filtered by: a page's file name without
 * its extension (its `<title>` is read later, by the card), any other file's
 * full name.
 */
export function looseFileTitle(file: LooseFile): string {
  return file.kind === 'html' ? htmlDisplayName(file.path) : file.name
}

/**
 * The loose files whose name holds `needle` (already trimmed and
 * lowercased, as the folder page's title filter keeps it); every file for an
 * empty needle.
 */
export function filterLooseFiles(
  files: readonly LooseFile[],
  needle: string,
): readonly LooseFile[] {
  return needle === ''
    ? files
    : files.filter((file) => file.name.toLocaleLowerCase().includes(needle))
}

/**
 * A folder's notes and loose files as one list, in the page's sort: a file
 * is a document of the folder like any note, so it takes its place by date
 * or name instead of a section of its own. Pinned notes still lead; a file is
 * never pinned. `notes` arrive in that sort already, so their pinned order
 * holds. A `null` sort keeps the notes' own order (search relevance) and
 * lists the files after them. `titleOf` reads a note's title, whatever shape
 * the list keeps it in.
 */
export function mergeFolderItems<T extends MergeableNote>(
  notes: readonly T[],
  files: readonly LooseFile[],
  sort: AllNotesSort | null,
  titleOf: (note: T) => string,
  openedAt?: OpenedAtByPath,
): FolderItem<T>[] {
  const noteItems = notes.map((note) => ({
    path: note.path,
    title: titleOf(note),
    mtime: note.mtime,
    isPinned: note.isPinned,
    item: { kind: 'note', path: note.path, note } as const,
  }))
  if (files.length === 0) {
    return noteItems.map((row) => row.item)
  }
  const fileItems = files.map((file) => ({
    ...sortableFile(file),
    item: { kind: 'file', path: file.path, file } as const,
  }))
  return (
    sort === null
      ? [...noteItems, ...fileItems]
      : sortNoteList([...noteItems, ...fileItems], sort, openedAt)
  ).map((row) => row.item)
}

/** A file as the note sort reads it: by its name and date, never pinned. */
function sortableFile(file: LooseFile): SortableNoteRow {
  return { path: file.path, title: looseFileTitle(file), mtime: file.modifiedMs, isPinned: false }
}

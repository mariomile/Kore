import { foldGraphPath } from '../graph/paths'
import { TYPE_FOLDER_TITLE_SEGMENT } from './tag-type'

/**
 * Where a type's new notes are born: its `folder:` (see `TagType.folder`).
 * Pure policy, shared by every surface that creates a typed note; the CLI
 * mirrors it in `apps/cli/src/commands/new.rs`. Existing notes never move.
 */

/** The folder part of a type's home, without a trailing `{title}` segment. */
export function typeHomeFolder(folder: string): string {
  return isFolderNoteHome(folder) ? folder.split('/').slice(0, -1).join('/') : folder
}

/** True when the home gives each note its own folder (`…/{title}`). */
export function isFolderNoteHome(folder: string): boolean {
  return folder.split('/').at(-1) === TYPE_FOLDER_TITLE_SEGMENT
}

/**
 * A type's home moved to the folder `base` (null clears it), keeping the
 * layout of the home it replaces: a home giving each note its own folder
 * (`…/{title}`) stays one.
 */
export function withTypeHomeFolder(home: string | null, base: string | null): string | null {
  return base !== null && home !== null && isFolderNoteHome(home)
    ? `${base}/${TYPE_FOLDER_TITLE_SEGMENT}`
    : base
}

/**
 * The graph-relative folder a new note titled `stem` (its file stem) of a
 * type with home `folder` is created in: the folder itself, or
 * `<folder>/<stem>` under the folder-note layout.
 */
export function typedNoteFolder(folder: string, stem: string): string {
  return isFolderNoteHome(folder) ? `${typeHomeFolder(folder)}/${stem}` : folder
}

/**
 * Each type-linked folder's icon, keyed by the folded folder path: the folder
 * a type's new notes are born in shows that type's icon in the sidebar tree,
 * so "new notes here are a Person" reads at a glance. Types with no icon or no
 * home folder add nothing; when two types share a folder the first one wins.
 */
export function typeFolderIcons(
  types: readonly { readonly type: { readonly folder?: string; readonly icon?: string } }[],
): ReadonlyMap<string, string> {
  const icons = new Map<string, string>()
  for (const { type } of types) {
    if (type.folder === undefined || type.icon === undefined) continue
    const key = foldGraphPath(typeHomeFolder(type.folder))
    if (key !== '' && !icons.has(key)) icons.set(key, type.icon)
  }
  return icons
}

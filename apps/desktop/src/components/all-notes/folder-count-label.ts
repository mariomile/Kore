import type { FolderTreeFolder } from '@kore/core'
import { noteCountLabel } from '@/lib/note-count-label'

/** "12 notes", plus its folders when it has some: "3 folders · 12 notes". */
export function folderCountLabel(folder: FolderTreeFolder): string {
  const notes = noteCountLabel(folder.noteCount)
  const folders = folder.folders.length
  return folders === 0 ? notes : `${folders} ${folders === 1 ? 'folder' : 'folders'} · ${notes}`
}

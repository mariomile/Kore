import type { FolderTreeFolder } from '@kore/core'

/** "12 notes", plus its folders when it has some: "3 folders · 12 notes". */
export function folderCountLabel(folder: FolderTreeFolder): string {
  const notes = `${folder.noteCount} ${folder.noteCount === 1 ? 'note' : 'notes'}`
  const folders = folder.folders.length
  return folders === 0 ? notes : `${folders} ${folders === 1 ? 'folder' : 'folders'} · ${notes}`
}

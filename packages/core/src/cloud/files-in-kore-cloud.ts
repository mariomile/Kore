import { listAttachments, listFiles, readNote } from '../graph/commands'
import type { CloudFileState } from './file-sync-engine'
import type { CloudSyncState } from './sync-state'

/**
 * The open vault's files that Kore Cloud holds exactly as they are here. A
 * device about to be wiped may leave these behind and nothing else: private
 * notes, files over the size limits, recordings, hidden settings and edits
 * not pushed yet are all missing from this list.
 *
 * Asks what sync agreed on rather than repeating its rules, so a kind of file
 * sync does not know about is never taken for a synced one. Call it once a
 * sync round is over: until then a downloaded file has no agreed time yet.
 */
export async function filesInKoreCloud(
  generation: number,
  agreed: { notes: CloudSyncState; files: CloudFileState },
): Promise<string[]> {
  const [notes, attachments, syncedNotes, syncedFiles] = await Promise.all([
    listFiles(generation),
    listAttachments(generation),
    agreed.notes.all(),
    agreed.files.all(),
  ])
  const held: string[] = []
  for (const note of notes) {
    const synced = syncedNotes.get(note.path)
    if (
      synced !== undefined &&
      (synced.modifiedMs === note.modifiedMs ||
        (await readNote(note.path, generation)) === synced.source)
    ) {
      held.push(note.path)
    }
  }
  for (const file of attachments) {
    const synced = syncedFiles.get(file.path)
    if (synced?.size === file.size && synced.modifiedMs === file.modifiedMs) {
      held.push(file.path)
    }
  }
  return held
}

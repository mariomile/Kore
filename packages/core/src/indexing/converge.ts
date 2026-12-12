import { parseNote, splitFrontmatter } from '../markdown'
import {
  createIndexApplyBatch,
  createMtimeTouchBatch,
  type SkippedIndexedNote,
} from './apply-batch'
import { gatherAssetDescriptionText } from './asset-description-text'
import { hashContent } from './hash'
import { buildIndexedNote, type IndexedNote } from './indexed-note'
import { parseBodyPaced } from './pacing'

/**
 * Parse `content` and flatten it into the note's index projection — the one
 * home of the parse → asset-description-gather → build step that every
 * indexing path (single note, rebuild, reconcile, watcher batch) shares.
 * Callers hash first: the hash gates whether this (comparatively expensive)
 * step runs at all.
 */
export async function buildNoteProjection(
  path: string,
  content: string,
  facts: { fileHash: string; mtime: number },
): Promise<IndexedNote> {
  // Paced: a long note (a meeting transcript, a big import) parses across
  // short tasks, so an index pass after an update or a bulk rename never
  // freezes the screen for one file's whole parse.
  const bodyTree = await parseBodyPaced(splitFrontmatter(content).body)
  const parsed = parseNote({ path, source: content, bodyTree })
  const assetText = await gatherAssetDescriptionText(parsed.assets.map((asset) => asset.path))
  return buildIndexedNote(parsed, {
    fileHash: facts.fileHash,
    mtime: facts.mtime,
    source: content,
    assetText,
  })
}

/** What the index last recorded for a file. */
export interface StoredFileFacts {
  mtime: number
  fileHash: string
}

/** What converging one note did. */
export type Converged =
  /** The content matched the row; at most its mtime was re-stamped. */
  | { kind: 'unchanged' }
  /** The content changed; its new projection is queued for the next write. */
  | { kind: 'projected'; projection: IndexedNote }
  /** The pass stopped being current before the write. */
  | { kind: 'stopped' }

/**
 * Bring notes' index rows in line with their content, one file at a time,
 * for the two passes that do it: the watcher batch (`applyIndexChanges`) and
 * the open reconcile (`reconcileIndex`). Owning the step once keeps the two
 * from drifting on the rules that matter:
 *
 * - **The hash decides.** Content whose hash matches the row skips the write.
 * - **A matching hash with a moved mtime re-stamps the row**, so the next
 *   pass takes the read-free path; left alone it would mismatch, and cost a
 *   read, forever.
 * - **Changed notes share transactions**: projections queue on one
 *   `index_apply_batch`, re-stamps on one touch batch.
 * - **Nothing is written once `isCurrent()` turns false**, checked after
 *   every await, so a superseded or suspended pass stops cleanly.
 */
export interface NoteConvergence {
  /** Converge `path` to `content`; `mtime` stamps the row (now when unknown). */
  converge(
    path: string,
    content: string,
    stored: StoredFileFacts | undefined,
    mtime: number | undefined,
  ): Promise<Converged>
  /** Write the queued projections (before a remove that must land after them). */
  flushProjections(): Promise<void>
  /** Write everything queued: projections, then re-stamps. */
  flush(): Promise<void>
  /** Rows written so far, projections and re-stamps together. */
  applied(): number
}

export function createNoteConvergence(
  generation: number,
  isCurrent: () => boolean,
  onSkippedNote?: (note: SkippedIndexedNote) => void,
): NoteConvergence {
  const projections = createIndexApplyBatch(generation, onSkippedNote)
  const touches = createMtimeTouchBatch(generation)
  return {
    async converge(path, content, stored, mtime) {
      const fileHash = await hashContent(content)
      if (!isCurrent()) {
        return { kind: 'stopped' }
      }
      if (stored?.fileHash === fileHash) {
        if (mtime !== undefined && stored.mtime !== mtime) {
          await touches.add({ path, mtime })
        }
        return { kind: 'unchanged' }
      }
      const projection = await buildNoteProjection(path, content, {
        fileHash,
        mtime: mtime ?? Date.now(),
      })
      if (!isCurrent()) {
        return { kind: 'stopped' }
      }
      await projections.add(projection)
      return { kind: 'projected', projection }
    },
    flushProjections: () => projections.flush(),
    async flush() {
      await projections.flush()
      if (isCurrent()) {
        await touches.flush()
      }
    },
    applied: () => projections.applied() + touches.applied(),
  }
}

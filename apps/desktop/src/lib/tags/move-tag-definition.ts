import { indexNote } from '@kore/core'
import { moveNoteCarryingSession } from '@/editor/move-note'

/**
 * Move a tag's definition note (`tags/type/company.md` → `tags/company.md`)
 * and file it under its new tag in the index. The move carries the note's
 * index rows, its `tag_types` row included, but that row's key derives from
 * the path and Rust never folds, so it would keep naming the old tag: the
 * sidebar and the settings would show a type nothing carries anymore, and
 * the renamed one as untyped. Re-projecting the destination rewrites the row
 * (and runs the inheritance pass) on the index generation.
 */
export async function moveTagDefinition(
  from: string,
  to: string,
  generations: { graph: number; index: number | null },
): Promise<void> {
  await moveNoteCarryingSession(from, to, generations.graph)
  if (generations.index !== null) {
    await indexNote(to, { generation: generations.index })
  }
}

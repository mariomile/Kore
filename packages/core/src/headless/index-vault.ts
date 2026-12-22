import { openIndex } from '../indexing/commands'
import { rebuildIndex, syncIndex } from '../indexing/indexer'
import { embedIndexPass } from './embed-index'

export interface IndexVaultOptions {
  /** Rewrite every row (`--rebuild`) instead of reconciling what moved. */
  rebuild: boolean
  /**
   * Writes notes into the vault once it is indexed (`kore sources`), so what
   * it wrote is indexed in the same run. Resolves whether it wrote any.
   */
  pull?: (generation: number) => Promise<boolean>
}

/**
 * One headless index run over the installed bridge: the projection the
 * desktop app builds on open, then the embedding pass when the host has the
 * model ({@link embedIndexPass}). Resolves the process's exit code: 0 when the
 * index is current, 2 when some notes were skipped (unreadable or failing to
 * parse; each one is named on stderr).
 */
export async function indexVault({ rebuild, pull }: IndexVaultOptions): Promise<number> {
  let skipped = 0
  const generation = await openIndex()
  const options = {
    generation,
    onSkippedNote: (note: { path: string; message: string }): void => {
      skipped += 1
      console.error(`kore index: skipped ${note.path}: ${note.message}`)
    },
  }
  await embedIndexPass({
    generation,
    full: rebuild,
    indexNotes: async () => {
      await (rebuild ? rebuildIndex(options) : syncIndex(options))
      if (pull !== undefined && (await pull(generation))) {
        await syncIndex(options)
      }
    },
  })
  return skipped > 0 ? 2 : 0
}

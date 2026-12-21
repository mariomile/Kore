import { readVaultSettings } from '../connectors/vault-settings'
import { embedEnsure, embedStatus } from '../embeddings/commands'
import { semanticExcludedFolders } from '../embeddings/exclusions'
import { backfillEmbeddings } from '../embeddings/pipeline'
import { setIndexMeta } from '../indexing/commands'
import { db } from '../indexing/db'
import { getIndexMeta } from '../indexing/queries'

/**
 * The `index_meta` key naming the last full embedding backfill: its model, the
 * excluded folders it ran with and its day.
 */
const BACKFILL_KEY = 'headless_embedding_backfill'

/** Every indexed note's content hash, to tell what an index pass changed. */
export async function indexedFileHashes(): Promise<ReadonlyMap<string, string>> {
  const rows = await db.selectFrom('notes').select(['path', 'fileHash']).execute()
  return new Map(rows.map((row) => [row.path, row.fileHash]))
}

/**
 * Bring the vectors up to date after an index pass; `before` is
 * {@link indexedFileHashes} from before it. A host without a model does
 * nothing.
 *
 * `kore index` runs after every pause in the user's edits, and a full backfill
 * reads and parses the whole vault to find nothing to do, so a run embeds only
 * the notes it re-indexed, and loads the model only when there are some. Once
 * a day (and when the model or the excluded folders change, or a run stopped
 * halfway) it is the full backfill, which heals what this run can't see: notes
 * indexed by a run without the model, a changed asset description.
 */
export async function embedIndexedNotes(
  generation: number,
  before: ReadonlyMap<string, string>,
): Promise<void> {
  const found = await embedStatus()
  if (found.status !== 'ready' && found.status !== 'unloaded') {
    return
  }
  const excludedFolders = semanticExcludedFolders(await readVaultSettings(generation))
  const today = new Date().toISOString().slice(0, 10)
  const stamp = JSON.stringify([found.model, excludedFolders, today])
  const settled = (await getIndexMeta(BACKFILL_KEY)) === stamp
  const changed = new Set<string>()
  for (const [path, fileHash] of await indexedFileHashes()) {
    if (before.get(path) !== fileHash) {
      changed.add(path)
    }
  }
  if (settled && changed.size === 0) {
    return
  }

  // Unstamped until the vectors are written: a run stopped from here on, or one
  // that can't load the model, makes the next one a full backfill.
  await setIndexMeta(BACKFILL_KEY, '', generation)
  const loaded = await embedEnsure()
  if (loaded.status !== 'ready') {
    const why = loaded.status === 'failed' ? loaded.message : loaded.status
    console.error(`kore index: semantic vectors left as they are: ${why}`)
    return
  }
  await backfillEmbeddings({
    generation,
    modelId: loaded.model,
    excludedFolders,
    ...(settled ? { only: changed } : {}),
  })
  await setIndexMeta(BACKFILL_KEY, stamp, generation)
}

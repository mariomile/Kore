import { z } from 'zod'
import { readVaultSettings } from '../connectors/vault-settings'
import { embedEnsure, embedStatus } from '../embeddings/commands'
import { semanticExcludedFolders } from '../embeddings/exclusions'
import { backfillEmbeddings } from '../embeddings/pipeline'
import { setIndexMeta } from '../indexing/commands'
import { db } from '../indexing/db'
import { getIndexMeta } from '../indexing/queries'

/** The `index_meta` key holding the {@link settlementSchema} of the last embedding pass. */
const SETTLEMENT_KEY = 'headless_embedding_backfill'

/**
 * What the stored vectors are known to cover: every note, for this scope (the
 * model, the excluded folders and the day), except the ones in `failed`.
 */
const settlementSchema = z.object({
  scope: z.string(),
  failed: z.array(z.string()),
})

type Settlement = z.infer<typeof settlementSchema>

function parseSettlement(stored: string | null): Settlement | null {
  if (!stored) {
    return null
  }
  try {
    return settlementSchema.parse(JSON.parse(stored))
  } catch {
    return null
  }
}

/** Every indexed note's content hash, to tell what an index pass changed. */
async function indexedFileHashes(): Promise<ReadonlyMap<string, string>> {
  const rows = await db.selectFrom('notes').select(['path', 'fileHash']).execute()
  return new Map(rows.map((row) => [row.path, row.fileHash]))
}

export interface EmbedIndexPassOptions {
  generation: number
  /** The pass repairs the index (`--rebuild`), so the vectors are checked in full too. */
  full: boolean
  /** The index pass whose changes are embedded. */
  indexNotes: () => Promise<void>
}

/**
 * Run an index pass, then bring the vectors up to date with it. A host without
 * a model only runs the pass.
 *
 * `kore index` runs after every pause in the user's edits, and a full backfill
 * reads and parses the whole vault to find nothing to do, so a run embeds only
 * the notes it re-indexed (and those the last run failed on), and loads the
 * model only when there are some. Once a day it is the full backfill, which
 * heals what no run can see, such as a changed asset description.
 *
 * The settlement is withdrawn before the pass writes its first hash and comes
 * back only once the vectors match again. A run that stops at any point, can't
 * load the model, or indexes changes without one makes the next a full backfill.
 */
export async function embedIndexPass(options: EmbedIndexPassOptions): Promise<void> {
  const { generation, full, indexNotes } = options
  const stored = await getIndexMeta(SETTLEMENT_KEY)
  const before = await indexedFileHashes()
  if (stored) {
    await setIndexMeta(SETTLEMENT_KEY, '', generation)
  }

  await indexNotes()

  const changed: string[] = []
  for (const [path, fileHash] of await indexedFileHashes()) {
    if (before.get(path) !== fileHash) {
      changed.push(path)
    }
  }
  const found = await embedStatus()
  if (found.status !== 'ready' && found.status !== 'unloaded') {
    if (stored && changed.length === 0) {
      await setIndexMeta(SETTLEMENT_KEY, stored, generation)
    }
    return
  }

  const excludedFolders = semanticExcludedFolders(await readVaultSettings(generation))
  const today = new Date().toISOString().slice(0, 10)
  const scope = JSON.stringify([found.model, excludedFolders, today])
  const settlement = parseSettlement(stored)
  const only =
    !full && settlement?.scope === scope ? new Set([...changed, ...settlement.failed]) : undefined
  const failed: string[] = []
  if (only?.size !== 0) {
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
      only,
      onFailed: (path) => {
        failed.push(path)
      },
    })
  }
  const settled: Settlement = { scope, failed }
  await setIndexMeta(SETTLEMENT_KEY, JSON.stringify(settled), generation)
}

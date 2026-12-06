import { z } from 'zod'
import { getBridge, type Unlisten } from '../ipc/bridge'
import { call } from '../ipc/invoke'

/** Typed bindings for the Rust embedding runtime + vector writes (Plan 09). */

/** Byte counts for an active model download; absent until it starts. */
export const embedProgressSchema = z.object({
  /** Bytes fetched so far. */
  downloaded: z.number().int().nonnegative(),
  /** Bytes the download will fetch in total. */
  total: z.number().int().nonnegative(),
})
export type EmbedProgress = z.infer<typeof embedProgressSchema>

export const embedStatusSchema = z.discriminatedUnion('status', [
  z.object({ status: z.literal('uninitialized') }),
  z.object({
    status: z.literal('loading'),
    progress: embedProgressSchema.optional(),
  }),
  z.object({ status: z.literal('ready'), model: z.string() }),
  /**
   * Loaded earlier and released after idling. Semantic search is still
   * available — an embed call reloads the model from the local cache — so
   * this must never be treated as "unavailable" the way `uninitialized` is.
   */
  z.object({ status: z.literal('unloaded'), model: z.string() }),
  z.object({ status: z.literal('failed'), message: z.string() }),
])
export type EmbedStatus = z.infer<typeof embedStatusSchema>

const voidSchema = z.null()
const vectorsSchema = z.array(z.array(z.number()))

export function embedStatus(): Promise<EmbedStatus> {
  return call('embed_status', {}, embedStatusSchema)
}

/** Load (downloading on first use) the model. Resolves with the outcome. */
export function embedEnsure(): Promise<EmbedStatus> {
  return call('embed_ensure', {}, embedStatusSchema)
}

/** Whether the whole model file is on disk, so a load needs no download. */
export function embedModelDownloaded(): Promise<boolean> {
  return call('embed_model_downloaded', {}, z.boolean())
}

/**
 * Release a loaded model now; the next embed reloads it from the local file.
 * The iPhone calls it when the app leaves the screen (iOS gives no GPU to a
 * background app). A model busy with an embed is left loaded.
 */
export async function embedRelease(): Promise<void> {
  await call('embed_release', {}, voidSchema)
}

/**
 * Maximum texts per native call, mirrored by `embed_batch::BATCH_SIZE`.
 * Each call completes pooling before another batch can retain raw outputs.
 */
export const EMBEDDING_BATCH_SIZE = 4

/**
 * Which side of a search a text is on: the model embeds a query and a note
 * chunk with different prompts, so the two must never be mixed up.
 */
export type EmbedPurpose = 'query' | 'document'

/** Embed a bounded batch → unit vectors; reloads an idle model. */
export function embedTexts(texts: string[], purpose: EmbedPurpose): Promise<number[][]> {
  if (texts.length > EMBEDDING_BATCH_SIZE) {
    throw new Error(`An embedding request cannot exceed ${EMBEDDING_BATCH_SIZE} texts`)
  }
  return call('embed_texts', { texts, purpose }, vectorsSchema)
}

/** One chunk in the `embed_apply` payload; `vector` only for new/changed. */
export interface EmbedChunkPayload {
  heading: string | null
  posFrom: number
  posTo: number
  text: string
  contentHash: string
  modelId: string
  vector: number[] | null
}

/** Replace a note's chunk set (hash-diff applied in Rust; generation-pinned). */
export async function embedApply(
  path: string,
  chunks: EmbedChunkPayload[],
  generation: number,
): Promise<void> {
  await call('embed_apply', { path, chunks, generation }, voidSchema)
}

/** Drop a deleted note's chunks + vectors (generation-pinned). */
export async function embedRemove(path: string, generation: number): Promise<void> {
  await call('embed_remove', { path, generation }, voidSchema)
}

/** Live runtime status changes (download started/finished/failed). */
export function subscribeEmbedStatus(handler: (status: EmbedStatus) => void): Promise<Unlisten> {
  return getBridge().listen('embed:status', (payload) => {
    const parsed = embedStatusSchema.safeParse(payload)
    if (parsed.success) {
      handler(parsed.data)
    } else {
      console.error('invalid embed:status payload:', parsed.error)
    }
  })
}

import { sql } from 'kysely'
import { db, queryBatch } from '../indexing/db'
import { searchWithFilters } from '../indexing/filtered-search'
import { literalSearchQuery } from '../indexing/filter-query'
import { embedTexts } from './commands'

/**
 * The shared retrieval contract (Plan 09): one `retrieve()` for search and AI.
 * Lexical = FTS (title-boosted); semantic = embed the query, KNN over chunks,
 * drop neighbors past the noise cutoff, dedupe to best chunk per note;
 * hybrid = reciprocal rank fusion of the two
 * (deterministic, no tuned weights). Private notes stay locally recallable —
 * `excludePrivateContent` strips their *content* for callers that ship hits to
 * external services (Plan 10), enforced again at the AI boundary.
 */

export interface RetrievalHit {
  path: string
  title: string
  score: number
  /** Chunk text (semantic) or highlight-markered FTS snippet (lexical). */
  snippet: string
  heading: string | null
  isPrivate: boolean
}

export interface RetrieveOptions {
  limit?: number
  mode?: 'semantic' | 'lexical' | 'hybrid'
  /** AI callers set true: private hits keep title/flag but lose content. */
  excludePrivateContent?: boolean
}

const KNN_CANDIDATES = 24

/**
 * Neighbors farther than this cosine distance are noise, not matches: KNN
 * always fills the candidate list with the nearest chunks however unrelated
 * they are (worst in small graphs), so without a cutoff a gibberish query
 * still "finds" notes. 0.6 is upstream's calibration for EmbeddingGemma at
 * 256 dimensions (an English and Chinese notes corpus): almost every correct
 * note's best chunk is nearer, and almost every unrelated or gibberish query's
 * nearest chunk is farther. The CLI uses the same cutoff (`semantic.rs`). The
 * `embedding_vectors` table's metric is cosine, so vec0 distances threshold
 * directly.
 */
const MAX_COSINE_DISTANCE = 0.6

export interface ChunkHitRow {
  path: string
  title: string
  heading: string | null
  text: string
  isPrivate: number
  distance: number
}

/**
 * Collapse KNN chunk rows (ordered nearest-first) into one hit per note —
 * the best chunk wins. Rows past {@link MAX_COSINE_DISTANCE} are dropped
 * rather than padded in, and `excludePath` removes the seed note itself when
 * the query came from a stored note vector. The score is cosine similarity
 * (the vec0 table's metric is cosine) for callers that want magnitudes.
 */
export function bestChunkPerNote(
  rows: readonly ChunkHitRow[],
  limit: number,
  excludePath?: string,
): RetrievalHit[] {
  const byNote = new Map<string, RetrievalHit>()
  for (const row of rows) {
    if (row.distance > MAX_COSINE_DISTANCE) {
      continue
    }
    if (row.path === excludePath || byNote.has(row.path)) {
      continue
    }
    byNote.set(row.path, {
      path: row.path,
      title: row.title,
      score: 1 - row.distance,
      snippet: row.text.trim(),
      heading: row.heading,
      isPrivate: row.isPrivate !== 0,
    })
  }
  return [...byNote.values()].slice(0, limit)
}

async function semanticHits(query: string, limit: number): Promise<RetrievalHit[]> {
  const [vector] = await embedTexts([query], 'query')
  const result = await sql<ChunkHitRow>`
    SELECT c.note_path AS path, n.title, c.heading, c.text,
           n.is_private AS isPrivate, v.distance
    FROM embedding_vectors v
    JOIN embedding_chunks c ON c.id = v.rowid
    JOIN notes n ON n.path = c.note_path
    WHERE v.embedding MATCH ${JSON.stringify(vector)} AND k = ${KNN_CANDIDATES}
    ORDER BY v.distance
  `.execute(db)
  return bestChunkPerNote(result.rows, limit)
}

async function lexicalHits(query: string, limit: number): Promise<RetrievalHit[]> {
  // Literal on purpose: retrieve() receives raw text (often from AI callers,
  // Plan 10) where palette filter tokens like "is:daily" inside a sentence
  // must stay search terms, not become constraints.
  const hits = await searchWithFilters(literalSearchQuery(query), { limit })
  if (hits.length === 0) {
    return []
  }
  const flags = await db
    .selectFrom('notes')
    .where(
      'path',
      'in',
      hits.map((hit) => hit.path),
    )
    .select(['path', 'isPrivate'])
    .execute()
  const privateByPath = new Map(flags.map((row) => [row.path, row.isPrivate !== 0]))
  return hits.map((hit, index) => ({
    path: hit.path,
    title: hit.title,
    score: 1 / (1 + index), // FTS rank order; raw bm25 scores are not exposed
    snippet: hit.snippet ?? '',
    heading: null,
    isPrivate: privateByPath.get(hit.path) ?? false,
  }))
}

/** Reciprocal rank fusion: order-based, scale-free, deterministic. */
export function fuseRanked(lists: RetrievalHit[][], limit: number): RetrievalHit[] {
  const K = 60 // the standard RRF damping constant
  const fused = new Map<string, { hit: RetrievalHit; score: number }>()
  for (const list of lists) {
    for (const [index, hit] of list.entries()) {
      const entry = fused.get(hit.path)
      const score = 1 / (K + index + 1)
      if (entry) {
        entry.score += score
        // Prefer a snippet-bearing form when one side lacks content.
        if (entry.hit.snippet === '' && hit.snippet !== '') {
          entry.hit = { ...hit }
        }
      } else {
        fused.set(hit.path, { hit: { ...hit }, score })
      }
    }
  }
  return [...fused.values()]
    .sort((a, b) => b.score - a.score)
    .slice(0, limit)
    .map(({ hit, score }) => ({ ...hit, score }))
}

/** Strip private notes' content while keeping the hit + flag. */
function withPrivacy(hits: RetrievalHit[], excludePrivateContent: boolean): RetrievalHit[] {
  if (!excludePrivateContent) {
    return hits
  }
  return hits.map((hit) => (hit.isPrivate ? { ...hit, snippet: '', heading: null } : hit))
}

export async function retrieve(query: string, options?: RetrieveOptions): Promise<RetrievalHit[]> {
  const limit = options?.limit ?? 12
  const mode = options?.mode ?? 'hybrid'
  const excludePrivateContent = options?.excludePrivateContent ?? false

  if (mode === 'lexical') {
    return withPrivacy(await lexicalHits(query, limit), excludePrivateContent)
  }
  if (mode === 'semantic') {
    return withPrivacy(await semanticHits(query, limit), excludePrivateContent)
  }
  // Hybrid degrades, never breaks: a failing semantic leg (embed error, vec
  // query error — even while the runtime claims ready) must not take lexical
  // search down with it. A failing lexical leg is a real error and throws.
  // Do not release callers' admission slots while the native embedding still runs.
  const [lexical, semantic] = await Promise.allSettled([
    lexicalHits(query, limit),
    semanticHits(query, limit),
  ])
  if (semantic.status === 'rejected') {
    console.error('semantic leg failed; serving lexical only:', semantic.reason)
  }
  if (lexical.status === 'rejected') {
    throw lexical.reason
  }
  return withPrivacy(
    fuseRanked([lexical.value, semantic.status === 'fulfilled' ? semantic.value : []], limit),
    excludePrivateContent,
  )
}

/**
 * KNN result lists from several seed vectors, merged nearest-first so
 * {@link bestChunkPerNote} keeps each note's best distance across seeds.
 */
export function mergeNearestFirst(lists: ReadonlyArray<readonly ChunkHitRow[]>): ChunkHitRow[] {
  return lists.flat().sort((a, b) => a.distance - b.distance)
}

/**
 * Seed-vector cap for {@link relatedNotes}: one KNN query runs per seed, so
 * a pathological note (a huge import) must not turn every sidebar refetch
 * into hundreds of queries. Sixteen seeds cover ~16k chars of note text —
 * past any real daily note — before later topics stop influencing neighbors.
 * The MATCH arms share one `db_query_batch` IPC (capped in Rust at 32).
 */
const MAX_RELATED_SEEDS = 16

/**
 * sqlite-vec KNN arm used by {@link relatedNotes}. Bound parameters are the
 * seed vector JSON and `k`; private notes stay out of the neighbor list
 * (this feed is a recall surface, not an AI payload).
 */
export const RELATED_KNN_SQL = `SELECT c.note_path AS path, n.title, c.heading, c.text,
           n.is_private AS isPrivate, v.distance
    FROM embedding_vectors v
    JOIN embedding_chunks c ON c.id = v.rowid
    JOIN notes n ON n.path = c.note_path
    WHERE v.embedding MATCH ? AND k = ? AND n.is_private = 0
    ORDER BY v.distance`

/** One MATCH query per seed, shipped together through {@link queryBatch}. */
export function relatedKnnQueries(
  vectors: readonly string[],
): { sql: string; params: readonly unknown[] }[] {
  return vectors.map((vector) => ({
    sql: RELATED_KNN_SQL,
    params: [vector, KNN_CANDIDATES],
  }))
}

/**
 * Semantic neighbors of an existing note, seeded by its own **stored** chunk
 * vectors — no re-embedding, no pane-provided seed text: the embedding sync
 * keeps chunks current on every save, so a call always reads the note as it
 * was last embedded. Callers own their own refresh cadence (the desktop panel
 * computes once per note per session); this is a read, and a costly one.
 * Every chunk seeds its own MATCH arm (capped at {@link MAX_RELATED_SEEDS}),
 * the arms share one IPC, and the lists merge nearest-first, so a multi-topic
 * note — a daily note above all — surfaces neighbors for anything written in
 * it, not just its lead paragraph.
 * Returns [] when the note has no vectors yet (model never enabled, or not
 * yet embedded). Candidates past {@link MAX_COSINE_DISTANCE} are dropped
 * rather than padded in, so a sparse graph shows few (or no) neighbors
 * instead of wrong ones.
 */
export async function relatedNotes(path: string, limit = 10): Promise<RetrievalHit[]> {
  const seeds = await sql<{ vec: string }>`
    SELECT vec_to_json(v.embedding) AS vec
    FROM embedding_chunks c
    JOIN embedding_vectors v ON v.rowid = c.id
    WHERE c.note_path = ${path}
    ORDER BY c.pos_from
    LIMIT ${MAX_RELATED_SEEDS}
  `.execute(db)
  if (seeds.rows.length === 0) {
    return []
  }
  const neighborLists = await queryBatch<ChunkHitRow>(
    relatedKnnQueries(seeds.rows.map((seed) => seed.vec)),
  )
  return bestChunkPerNote(mergeNearestFirst(neighborLists), limit, path)
}

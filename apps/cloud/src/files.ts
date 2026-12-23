import { hex } from './hex'
import { deletionPressure, setDeletionHold, type DeletionPressure } from './cache'
import {
  FILES_FREE_LIMIT_BYTES,
  MAX_FILE_BYTES,
  isFileHash,
  isSyncedFilePath,
} from '@kore/core/cloud/file-rules'
import { z } from 'zod'
import { RESERVE_SEQ, seqAt } from './store'
import { onePerNote, storedPaths } from './spelling'
import { DELETION_WINDOW_MS, MAX_PUSH_WRITES, applyPush, asSent, feedPage } from './sync'

/**
 * Attachments (PDFs, images, audio) in Kore Cloud, the same two-way sync as
 * notes with the bytes kept apart: each file's bytes are a blob in the
 * user's R2 bucket under their SHA-256, and D1 keeps one row per path with
 * the blob it holds now, a version for compare-and-swap and the vault-wide
 * `seq`, so the live channel wakes devices for files as for notes.
 *
 * - `PUT /sync/files/blob/<sha256>`: the raw bytes. R2 checks them against
 *   the hash, so a blob is always what its name says. Sending one already
 *   stored is a no-op: a file shared by several paths, or uploaded twice,
 *   is stored once.
 * - `GET /sync/files/blob/<sha256>`: the bytes back; `HEAD` says whether it is stored.
 * - `POST /sync/files/push` with `{ writes: [{ path, hash | null, size, baseVersion }] }`:
 *   point paths at stored blobs (or delete them), each guarded by the version
 *   the device last saw, with the same mass-deletion hold as notes.
 * - `GET /sync/files/changes?since=<seq>&limit=<n>`: the file feed.
 *
 * Replaced blobs stay in R2 (a file's earlier versions remain recoverable);
 * `blobs` records every stored one with its size, for the storage meter.
 * Without an R2 binding (R2 not turned on in the account) every route
 * answers 503 and `/info` reports `files: false`.
 */

/** One row of the file feed; `hash: null` is a deletion. */
export interface FileChange {
  path: string
  hash: string | null
  size: number
  version: number
  seq: number
  author: string | null
  /** A deletion that is half of a move: the path the file went to. */
  movedTo?: string
}

/** One write of a push: point `path` at a stored blob, or delete it. */
export interface FileWriteRequest {
  path: string
  hash: string | null
  size: number
  baseVersion: number
  author?: string | null
  /** With a deletion: half of a move, the path the file went to (see `applyPush`). */
  movedTo?: string | undefined
}

export type FileWriteOutcome =
  | { status: 'ok'; version: number; seq: number }
  | { status: 'conflict'; version: number; hash: string | null; size: number }

/** Why a write naming a blob that was never uploaded is refused. */
export const MISSING_BLOB_REASON = 'missingBlob'

/** Blobs live under this prefix in the bucket. */
function blobKey(hash: string): string {
  return `blobs/${hash}`
}

const UPSERT = `INSERT INTO files(path, hash, size, version, seq, updated_at, deleted, author)
  VALUES (?1, ?2, ?3, 1, ${seqAt('?6')}, ?4, 0, ?7)
  ON CONFLICT(path) DO UPDATE SET
    hash = excluded.hash, size = excluded.size, version = files.version + 1,
    seq = excluded.seq, updated_at = excluded.updated_at, deleted = 0, author = excluded.author,
    moved_to = NULL
  WHERE files.version = ?5 OR (files.deleted = 1 AND ?5 = 0)
  RETURNING version, seq`

/** The tombstone keeps the last hash, so a deleted file stays restorable from its blob. */
const TOMBSTONE = `UPDATE files SET deleted = 1, version = version + 1,
    seq = ${seqAt('?4')}, updated_at = ?3, author = ?5, moved_to = ?6
  WHERE path = ?1 AND version = ?2 AND deleted = 0
  RETURNING version, seq`

interface FileRow {
  path: string
  hash: string
  size: number
  version: number
  seq: number
  deleted: number
  author: string | null
}

/** File rows and blob records in D1, written the same compare-and-swap way as notes. */
export class FileStore {
  readonly #db: D1Database
  readonly #now: () => string
  readonly #onWrite: (seq: number) => void

  constructor(
    db: D1Database,
    now: () => string = () => new Date().toISOString(),
    onWrite: (seq: number) => void = () => {},
  ) {
    this.#db = db
    this.#now = now
    this.#onWrite = onWrite
  }

  async changes(since: number, limit: number): Promise<FileChange[]> {
    const { results } = await this.#db
      .prepare(
        'SELECT path, hash, size, version, seq, deleted, author, moved_to FROM files WHERE seq > ?1 ORDER BY seq LIMIT ?2',
      )
      .bind(since, limit)
      .all<FileRow & { moved_to: string | null }>()
    return results.map((row) => ({
      path: row.path,
      hash: row.deleted === 1 ? null : row.hash,
      size: row.deleted === 1 ? 0 : row.size,
      version: row.version,
      seq: row.seq,
      author: row.author,
      ...(row.moved_to === null ? {} : { movedTo: row.moved_to }),
    }))
  }

  /** Record a blob R2 now holds. */
  async addBlob(hash: string, size: number): Promise<void> {
    await this.#db
      .prepare('INSERT OR IGNORE INTO blobs(hash, size, stored_at) VALUES (?1, ?2, ?3)')
      .bind(hash, size, this.#now())
      .run()
  }

  /** Total bytes of every stored blob: what the bucket holds, kept by triggers (`schema.ts`). */
  async usedBytes(): Promise<number> {
    const row = await this.#db
      .prepare(`SELECT value AS used FROM counters WHERE name = 'blob_bytes'`)
      .first<{ used: number }>()
    return row?.used ?? 0
  }

  /** Live files, files deleted in the last `windowMs`, and whether a wipe is held. */
  async deletionPressure(windowMs: number): Promise<DeletionPressure> {
    return await deletionPressure(this.#db, 'files', this.#now(), windowMs)
  }

  async holdDeletions(held: boolean): Promise<void> {
    await setDeletionHold(this.#db, 'files', this.#now(), held)
  }

  /** Apply compare-and-swap writes in one batch; losers come back with the file as it is now. */
  async writeMany(requests: readonly FileWriteRequest[]): Promise<FileWriteOutcome[]> {
    if (requests.length === 0) {
      return []
    }
    const now = this.#now()
    const statements: D1PreparedStatement[] = [this.#db.prepare(RESERVE_SEQ).bind(requests.length)]
    for (const [index, request] of requests.entries()) {
      const offset = requests.length - 1 - index
      const author = request.author ?? null
      statements.push(
        request.hash === null
          ? this.#db
              .prepare(TOMBSTONE)
              .bind(request.path, request.baseVersion, now, offset, author, request.movedTo ?? null)
          : this.#db
              .prepare(UPSERT)
              .bind(
                request.path,
                request.hash,
                request.size,
                now,
                request.baseVersion,
                offset,
                author,
              ),
      )
    }
    const results = await this.#db.batch<{ version: number; seq: number }>(statements)
    const outcomes: (FileWriteOutcome | null)[] = requests.map((_, index) => {
      const row = results[index + 1]?.results[0]
      return row === undefined ? null : { status: 'ok', version: row.version, seq: row.seq }
    })
    const newest = Math.max(
      0,
      ...outcomes.map((outcome) => (outcome?.status === 'ok' ? outcome.seq : 0)),
    )
    if (newest > 0) {
      this.#onWrite(newest)
    }
    const lost = requests.filter((_, index) => outcomes[index] === null).map(({ path }) => path)
    if (lost.length === 0) {
      return outcomes as FileWriteOutcome[]
    }
    const current = await this.#rows(lost)
    return outcomes.map((outcome, index) => {
      if (outcome !== null) {
        return outcome
      }
      const request = requests[index] as FileWriteRequest
      const row = current.get(request.path)
      const gone = row === undefined || row.deleted === 1
      if (request.hash === null && gone) {
        return { status: 'ok', version: row?.version ?? 0, seq: row?.seq ?? 0 }
      }
      return {
        status: 'conflict',
        version: row?.version ?? 0,
        hash: gone ? null : row.hash,
        size: gone ? 0 : row.size,
      }
    })
  }

  /** Which of `paths` have a row, live or deleted, byte for byte. */
  async stored(paths: readonly string[]): Promise<ReadonlySet<string>> {
    return await storedPaths(this.#db, 'files', paths)
  }

  /** Whether a live file is at `path`. */
  async has(path: string): Promise<boolean> {
    const row = (await this.#rows([path])).get(path)
    return row !== undefined && row.deleted !== 1
  }

  /**
   * Keep `bytes` at `path` as the Worker's own write (the bookmark sync's
   * pictures): the blob into R2 under its hash, then the path pointed at it,
   * so every device pulls it like a file a device uploaded. A path already
   * holding a file is left as it is.
   */
  async keep(bucket: R2Bucket, path: string, bytes: ArrayBuffer, author: string): Promise<void> {
    const hash = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
    if ((await bucket.head(blobKey(hash))) === null) {
      await bucket.put(blobKey(hash), bytes, { sha256: hash })
    }
    await this.addBlob(hash, bytes.byteLength)
    await this.writeMany([{ path, hash, size: bytes.byteLength, baseVersion: 0, author }])
  }

  async #rows(paths: readonly string[]): Promise<Map<string, FileRow>> {
    const placeholders = paths.map((_, index) => `?${index + 1}`).join(', ')
    const { results } = await this.#db
      .prepare(
        `SELECT path, hash, size, version, seq, deleted, author FROM files WHERE path IN (${placeholders})`,
      )
      .bind(...paths)
      .all<FileRow>()
    return new Map(results.map((row) => [row.path, row]))
  }
}

/** The storage meter's files line: bytes stored against R2's free tier. */
export async function filesUsage(
  store: FileStore,
): Promise<{ usedBytes: number; limitBytes: number }> {
  return { usedBytes: await store.usedBytes(), limitBytes: FILES_FREE_LIMIT_BYTES }
}

function json(body: unknown, status = 200): Response {
  return Response.json(body, { status })
}

const writeSchema = z.object({
  path: z.string().max(1024),
  hash: z.string().nullable(),
  size: z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER),
  baseVersion: z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER),
})

const pushSchema = z.object({
  writes: z.array(writeSchema).max(MAX_PUSH_WRITES),
  confirmDeletions: z.boolean().optional(),
})

function rejectFileWrite(write: FileWriteRequest): string | null {
  if (!isSyncedFilePath(write.path)) {
    return 'not a vault-relative attachment path outside hidden folders'
  }
  if (write.hash !== null && !isFileHash(write.hash)) {
    return '`hash` must be a lowercase hex SHA-256'
  }
  if (write.size > MAX_FILE_BYTES) {
    return 'larger than Kore Cloud stores (95 MB)'
  }
  return null
}

async function push(request: Request, store: FileStore, bucket: R2Bucket): Promise<Response> {
  const parsed = pushSchema.safeParse(await request.json().catch(() => undefined))
  if (!parsed.success) {
    return json({ error: z.prettifyError(parsed.error) }, 400)
  }
  const sent = parsed.data.writes
  if (new Set(sent.map((write) => write.path)).size !== sent.length) {
    return json({ error: 'a path appears twice in one push' }, 400)
  }
  const writes = await onePerNote(sent, (paths) => store.stored(paths))
  const rejections = await Promise.all(
    writes.map(async (write) => {
      const reason = rejectFileWrite(write)
      if (
        reason === null &&
        write.hash !== null &&
        (await bucket.head(blobKey(write.hash))) === null
      ) {
        return MISSING_BLOB_REASON
      }
      return reason
    }),
  )
  const answer = await applyPush({
    writes,
    rejections,
    isDeletion: (write) => write.hash === null,
    isCreation: (write) => write.hash !== null && write.baseVersion === 0,
    confirmDeletions: parsed.data.confirmDeletions === true,
    pressure: () => store.deletionPressure(DELETION_WINDOW_MS),
    hold: (held) => store.holdDeletions(held),
    apply: (accepted) => store.writeMany(accepted),
  })
  return json(asSent(answer, sent))
}

async function putBlob(
  request: Request,
  hash: string,
  store: FileStore,
  bucket: R2Bucket,
): Promise<Response> {
  const size = Number(request.headers.get('content-length') ?? NaN)
  if (!Number.isSafeInteger(size) || size < 0 || request.body === null) {
    return json({ error: 'send the bytes with a Content-Length' }, 411)
  }
  if (size > MAX_FILE_BYTES) {
    return json({ error: 'larger than Kore Cloud stores (95 MB)' }, 413)
  }
  if ((await bucket.head(blobKey(hash))) === null) {
    try {
      // Streamed straight into R2, which rejects bytes that do not match the hash.
      await bucket.put(blobKey(hash), request.body, { sha256: hash })
    } catch {
      return json({ error: 'the bytes do not match their hash' }, 400)
    }
  }
  await store.addBlob(hash, size)
  return json({ hash, size })
}

async function getBlob(hash: string, bucket: R2Bucket): Promise<Response> {
  const object = await bucket.get(blobKey(hash))
  if (object === null) {
    return json({ error: 'not found' }, 404)
  }
  return new Response(object.body, {
    headers: {
      'content-type': 'application/octet-stream',
      'content-length': String(object.size),
      // A blob never changes: its name is its content.
      'cache-control': 'private, max-age=31536000, immutable',
    },
  })
}

const BLOB_ROUTE = '/sync/files/blob/'

/** Handle `/sync/files/*` (already authenticated like `/sync/*`). */
export async function handleFiles(
  request: Request,
  store: FileStore,
  bucket: R2Bucket | undefined,
): Promise<Response> {
  if (bucket === undefined) {
    return json({ error: 'files are off: R2 is not turned on for this Kore Cloud' }, 503)
  }
  const url = new URL(request.url)
  if (url.pathname.startsWith(BLOB_ROUTE)) {
    const hash = url.pathname.slice(BLOB_ROUTE.length)
    if (!isFileHash(hash)) {
      return json({ error: 'not found' }, 404)
    }
    if (request.method === 'PUT') {
      return await putBlob(request, hash, store, bucket)
    }
    if (request.method === 'GET') {
      return await getBlob(hash, bucket)
    }
    if (request.method === 'HEAD') {
      // Lets a device skip sending bytes Kore Cloud already holds.
      return new Response(null, { status: (await bucket.head(blobKey(hash))) === null ? 404 : 200 })
    }
  }
  if (url.pathname === '/sync/files/changes' && request.method === 'GET') {
    return await feedPage(url, async (since, limit) => ({
      changes: await store.changes(since, limit),
    }))
  }
  if (url.pathname === '/sync/files/push' && request.method === 'POST') {
    return await push(request, store, bucket)
  }
  return json({ error: 'not found' }, 404)
}

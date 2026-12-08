import { createHash } from 'node:crypto'
import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { FileStore, MISSING_BLOB_REASON, handleFiles } from './files'
import { NoteStore } from './store'

/** Just enough of an R2 bucket: head, get, and put that checks `sha256` like R2 does. */
function fakeBucket(): R2Bucket & { objects: Map<string, Uint8Array> } {
  const objects = new Map<string, Uint8Array>()
  const bucket = {
    objects,
    async head(key: string) {
      return objects.has(key) ? { key } : null
    },
    async get(key: string) {
      const bytes = objects.get(key)
      return bytes === undefined ? null : { body: new Blob([bytes]).stream(), size: bytes.length }
    },
    async put(key: string, body: ReadableStream, options: { sha256: string }) {
      const bytes = new Uint8Array(await new Response(body).arrayBuffer())
      if (createHash('sha256').update(bytes).digest('hex') !== options.sha256) {
        throw new Error('checksum mismatch')
      }
      objects.set(key, bytes)
    },
  }
  return bucket as unknown as R2Bucket & { objects: Map<string, Uint8Array> }
}

const PDF = new TextEncoder().encode('%PDF-1.7 a tiny pdf')
const PDF_HASH = createHash('sha256').update(PDF).digest('hex')

let files: FileStore
let bucket: ReturnType<typeof fakeBucket>

beforeEach(async () => {
  const db = fakeD1().binding
  await new NoteStore(db).ensureSchema()
  files = new FileStore(db)
  bucket = fakeBucket()
})

async function call(path: string, init?: RequestInit): Promise<Response> {
  return await handleFiles(new Request(`https://kore.example${path}`, init), files, bucket)
}

async function upload(bytes: Uint8Array, hash: string): Promise<Response> {
  return await call(`/sync/files/blob/${hash}`, {
    method: 'PUT',
    body: bytes,
    headers: { 'content-length': String(bytes.length) },
  })
}

async function push(writes: unknown[]): Promise<{ results: unknown[]; paused?: unknown }> {
  const response = await call('/sync/files/push', {
    method: 'POST',
    body: JSON.stringify({ writes }),
  })
  return (await response.json()) as { results: unknown[]; paused?: unknown }
}

describe('file sync API', () => {
  it('stores a blob, points a path at it, feeds the change and serves the bytes', async () => {
    expect((await upload(PDF, PDF_HASH)).status).toBe(200)
    expect(await files.usedBytes()).toBe(PDF.length)

    const first = await push([
      { path: 'assets/paper.pdf', hash: PDF_HASH, size: PDF.length, baseVersion: 0 },
    ])
    expect(first.results).toEqual([{ path: 'assets/paper.pdf', status: 'ok', version: 1, seq: 1 }])
    const stale = await push([
      { path: 'assets/paper.pdf', hash: PDF_HASH, size: PDF.length, baseVersion: 0 },
    ])
    expect(stale.results).toEqual([
      {
        path: 'assets/paper.pdf',
        status: 'conflict',
        version: 1,
        hash: PDF_HASH,
        size: PDF.length,
      },
    ])

    const feed = (await (await call('/sync/files/changes?since=0')).json()) as {
      changes: unknown[]
    }
    expect(feed.changes).toEqual([
      {
        path: 'assets/paper.pdf',
        hash: PDF_HASH,
        size: PDF.length,
        version: 1,
        seq: 1,
        author: null,
      },
    ])
    const bytes = new Uint8Array(await (await call(`/sync/files/blob/${PDF_HASH}`)).arrayBuffer())
    expect(bytes).toEqual(PDF)

    const removed = await push([{ path: 'assets/paper.pdf', hash: null, size: 0, baseVersion: 1 }])
    expect(removed.results).toMatchObject([{ path: 'assets/paper.pdf', status: 'ok', version: 2 }])
    // The blob stays: the deleted file is still recoverable.
    expect(bucket.objects.size).toBe(1)
  })

  it('refuses bytes that do not match their hash and paths whose blob never arrived', async () => {
    expect((await upload(new TextEncoder().encode('tampered'), PDF_HASH)).status).toBe(400)
    expect(bucket.objects.size).toBe(0)
    const pushed = await push([
      { path: 'assets/paper.pdf', hash: PDF_HASH, size: PDF.length, baseVersion: 0 },
      { path: 'notes/a.md', hash: PDF_HASH, size: 1, baseVersion: 0 },
    ])
    expect(pushed.results).toEqual([
      { path: 'assets/paper.pdf', status: 'rejected', reason: MISSING_BLOB_REASON },
      { path: 'notes/a.md', status: 'rejected', reason: expect.any(String) },
    ])
  })

  it('answers 503 while R2 is off', async () => {
    const response = await handleFiles(
      new Request('https://kore.example/sync/files/changes'),
      files,
      undefined,
    )
    expect(response.status).toBe(503)
  })
})

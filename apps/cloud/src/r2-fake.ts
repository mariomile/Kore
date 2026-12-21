import { createHash } from 'node:crypto'

/** Just enough of an R2 bucket: head, get, and put that checks `sha256` like R2 does. */
export function fakeBucket(): R2Bucket & { objects: Map<string, Uint8Array> } {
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
    async put(key: string, body: ReadableStream | ArrayBuffer, options: { sha256: string }) {
      const bytes = new Uint8Array(await new Response(body).arrayBuffer())
      if (createHash('sha256').update(bytes).digest('hex') !== options.sha256) {
        throw new Error('checksum mismatch')
      }
      objects.set(key, bytes)
    },
  }
  return bucket as unknown as R2Bucket & { objects: Map<string, Uint8Array> }
}

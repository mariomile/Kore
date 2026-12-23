import { isAttachmentPath } from '../graph/paths'

/**
 * The attachment rules Kore Cloud shares with the app's file sync (one copy,
 * so a file the app sends is judged exactly as the Worker judges it).
 * Attachments (PDFs, images, audio…) travel as content-addressed blobs: the
 * bytes live in the user's own R2 bucket under their SHA-256, and D1 keeps
 * one row per path naming the blob it holds now.
 */

/**
 * Largest attachment Kore Cloud stores. Workers on the Free and Pro plans
 * accept request bodies up to 100 MB; this leaves room for the headers. A
 * larger file stays on the device, like a note over 1 MB.
 */
export const MAX_FILE_BYTES = 95_000_000

/**
 * R2's free tier: 10 GB-month of storage. Counted in 1024³-byte GB, like the
 * database cap, so the Settings meter reads "10 GB". It compares against it.
 */
export const FILES_FREE_LIMIT_BYTES = 10 * 1024 * 1024 * 1024

/** The R2 bucket setup creates for attachments, bound to the Worker as `FILES`. */
export const FILES_BUCKET = 'kore-files'

/** A lowercase hex SHA-256, the only key a blob is stored or fetched under. */
export function isFileHash(hash: string): boolean {
  return /^[0-9a-f]{64}$/.test(hash)
}

/** A graph-relative attachment path that may sync (visible, a supported extension). */
export function isSyncedFilePath(path: string): boolean {
  return isAttachmentPath(path)
}

/**
 * The same path with its accents spelled the other ways Unicode allows. Kore
 * Cloud may hold several of them, while iOS and macOS keep one file for all.
 */
export function otherSpellings(path: string): string[] {
  return ['NFC', 'NFD'].map((form) => path.normalize(form)).filter((other) => other !== path)
}

/** The lowercase hex SHA-256 of `bytes`, the blob's address. */
export async function fileHash(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))
  return [...digest].map((byte) => byte.toString(16).padStart(2, '0')).join('')
}

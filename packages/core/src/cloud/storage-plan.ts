/**
 * The shape of Kore Cloud's space meter, shared by the Worker (which measures
 * it, `apps/cloud/src/storage.ts`) and the apps (which draw it). Dependency-free:
 * the Worker imports it.
 */

/** What fills Kore Cloud's database, in bytes that add up to `usedBytes`. */
export interface SyncStorageParts {
  /** The notes as they are now, with their search index. */
  notes: number
  /** Earlier versions kept for history (12 months). */
  history: number
  /** Deleted notes kept in the trash (12 months). */
  trash: number
}

/** Cloudflare's Workers plans, which set the database cap. */
export const CLOUD_PLANS = ['free', 'paid'] as const
export type CloudPlan = (typeof CLOUD_PLANS)[number]

export interface SyncStorage {
  usedBytes: number
  /** The plan's cap for one database: 500 MB on Workers Free, 10 GB on Workers Paid. */
  limitBytes: number
  /** Which plan the cap comes from; absent from a Worker older than 0.7.0. */
  plan?: CloudPlan
  /** The split of `usedBytes`; absent from a Worker older than 0.7.0. */
  parts?: SyncStorageParts
}

/**
 * PDFs, images and other attachments in Kore Cloud's file storage (R2),
 * against its free tier. Separate from {@link SyncStorage}: R2 has its own cap.
 */
export interface SyncFiles {
  usedBytes: number
  limitBytes: number
}

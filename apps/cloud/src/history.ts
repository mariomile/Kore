/** One kept earlier version of a note, without its text. */
export interface NoteVersion {
  id: number
  path: string
  version: number
  /** Who wrote this version; null for the owner. */
  author: string | null
  writtenAt: string
  /** When the next write replaced it (or deleted the note). */
  replacedAt: string
  replacedBy: string | null
  /** The write that replaced it was a deletion. */
  deleted: boolean
  /** The device that wrote it (`WriteRequest.device`); null before Worker 0.8.6. */
  device: string | null
  /** The device whose write replaced (or deleted) it; null before Worker 0.8.6. */
  replacedByDevice: string | null
  /** The reason its writer gave (an agent's `why`, a restore). */
  why: string | null
}

/** The note as it is now, for the top of its history; null when it is deleted or unknown. */
export interface LiveVersion {
  version: number
  author: string | null
  device: string | null
  why: string | null
  writtenAt: string
}

/** A kept version with its text, for showing or restoring it. */
export interface NoteVersionSource extends NoteVersion {
  source: string
}

interface VersionRow {
  id: number
  path: string
  version: number
  author: string | null
  written_at: string
  replaced_at: string
  replaced_by: string | null
  deleted: number
  device: string | null
  replaced_by_device: string | null
  why: string | null
}

const VERSION_COLUMNS =
  'id, path, version, author, written_at, replaced_at, replaced_by, deleted, device, replaced_by_device, why'

function toVersion(row: VersionRow): NoteVersion {
  return {
    id: row.id,
    path: row.path,
    version: row.version,
    author: row.author,
    writtenAt: row.written_at,
    replacedAt: row.replaced_at,
    replacedBy: row.replaced_by,
    deleted: row.deleted === 1,
    device: row.device,
    replacedByDevice: row.replaced_by_device,
    why: row.why,
  }
}

/** What Kore Cloud keeps of the notes as they were: the versions of each, and the trash. */
export class NoteHistory {
  readonly #db: D1Database

  constructor(db: D1Database) {
    this.#db = db
  }

  /** A note's kept versions, newest first (the live one is not among them). */
  async of(path: string, limit: number): Promise<NoteVersion[]>
  /** The same, each with its text (the Versions panel counts and shows changes). */
  async of(path: string, limit: number, withSource: true): Promise<NoteVersionSource[]>
  async of(path: string, limit: number, withSource = false): Promise<NoteVersion[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${VERSION_COLUMNS}${withSource ? ', source' : ''} FROM note_versions WHERE path = ?1
         ORDER BY replaced_at DESC, id DESC LIMIT ?2`,
      )
      .bind(path, limit)
      .all<VersionRow & { source?: string }>()
    return results.map((row) =>
      row.source === undefined ? toVersion(row) : { ...toVersion(row), source: row.source },
    )
  }

  /** Who wrote the note's live text, and when; null when it is deleted or was never written. */
  async live(path: string): Promise<LiveVersion | null> {
    const row = await this.#db
      .prepare(
        'SELECT version, author, device, why, updated_at FROM notes WHERE path = ?1 AND deleted = 0',
      )
      .bind(path)
      .first<{
        version: number
        author: string | null
        device: string | null
        why: string | null
        updated_at: string
      }>()
    return row === null
      ? null
      : {
          version: row.version,
          author: row.author,
          device: row.device,
          why: row.why,
          writtenAt: row.updated_at,
        }
  }

  /** One kept version with its text, or null when it was pruned or never existed. */
  async version(id: number): Promise<NoteVersionSource | null> {
    const row = await this.#db
      .prepare(`SELECT ${VERSION_COLUMNS}, source FROM note_versions WHERE id = ?1`)
      .bind(id)
      .first<VersionRow & { source: string }>()
    return row === null ? null : { ...toVersion(row), source: row.source }
  }

  /**
   * Deleted notes still in the trash, most recently deleted first: each one's
   * last kept version, the text it had when it was deleted.
   */
  async trash(limit: number): Promise<NoteVersion[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${VERSION_COLUMNS} FROM note_versions WHERE id IN (
           SELECT max(v.id) FROM note_versions v JOIN notes n ON n.path = v.path
           WHERE n.deleted = 1 AND n.moved_to IS NULL AND v.deleted = 1 GROUP BY v.path
         )
         ORDER BY replaced_at DESC LIMIT ?1`,
      )
      .bind(limit)
      .all<VersionRow>()
    return results.map(toVersion)
  }
}

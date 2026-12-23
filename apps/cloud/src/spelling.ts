/**
 * Unicode spells an accented letter in two ways: one character (NFC), or a
 * letter and an accent (NFD). Apple's file systems take both for the same
 * file, D1 compares bytes, so an app that sends the second spelling would
 * make a second note of one file (2026-12-21). Kore Cloud keeps NFC.
 */

/** Which of `paths` have a row in `table`, live or deleted, byte for byte. */
export async function storedPaths(
  db: D1Database,
  table: 'notes' | 'files',
  paths: readonly string[],
): Promise<ReadonlySet<string>> {
  const marks = paths.map((_, index) => `?${index + 1}`).join(', ')
  const { results } = await db
    .prepare(`SELECT path FROM ${table} WHERE path IN (${marks})`)
    .bind(...paths)
    .all<{ path: string }>()
  return new Set(results.map(({ path }) => path))
}

/**
 * The path each write lands on: its NFC spelling, unless a row already
 * exists under the one it was sent with. Such a second copy keeps its own
 * row, live or deleted, because the version an older app sends with it counts
 * that copy's writes: compared with the note's it could match by chance and
 * delete or replace a text that app never saw.
 */
export async function onePerNote<Write extends { path: string }>(
  writes: readonly Write[],
  stored: (paths: readonly string[]) => Promise<ReadonlySet<string>>,
): Promise<Write[]> {
  const decomposed = writes.map(({ path }) => path).filter((path) => path !== path.normalize('NFC'))
  if (decomposed.length === 0) {
    return [...writes]
  }
  const copies = await stored(decomposed)
  return writes.map((write) =>
    copies.has(write.path) ? write : { ...write, path: write.path.normalize('NFC') },
  )
}

/**
 * Whether two paths are one file on a device: Apple's file systems ignore
 * capitals. Apps land a move as a new file, then the old path to the trash,
 * which would take the only file there is.
 */
export function sameFile(path: string, other: string): boolean {
  const onDevice = (spelled: string): string => spelled.normalize('NFC').toLowerCase()
  return onDevice(path) === onDevice(other)
}

/** The tables that name a note by its path: its history, and what each connector wrote. */
const TABLES_BY_PATH = ['note_versions', 'x_posts', 'readwise_books', 'granola_meetings'] as const

/**
 * Takes away, once per database, the second copies older apps made before
 * {@link onePerNote}: each one that holds its note's exact text. One that
 * differs stays, for the apps to merge.
 *
 * The files on a device are the notes themselves, and an older app would trash
 * them for a deletion of the copy, so the feed never carries one: `seq` 0 is
 * before every cursor. `moved_to` keeps the copy out of the trash and of the
 * mass-deletion guard. The row stays, at the version older apps know, so what
 * they still send for it never lands on the note: an edit from one brings the
 * copy back.
 *
 * It reads every path once, so it belongs in the cron, never in a request.
 */
export async function retireCopies(db: D1Database): Promise<void> {
  const done = await db.prepare(`SELECT 1 FROM counters WHERE name = 'copies_retired'`).first()
  if (done !== null) {
    return
  }
  const { results } = await db
    .prepare('SELECT path FROM notes WHERE deleted = 0')
    .all<{ path: string }>()
  const live = new Set(results.map(({ path }) => path))
  const pairs = [...live]
    .map((copy) => ({ copy, note: copy.normalize('NFC') }))
    .filter(({ copy, note }) => copy !== note && live.has(note))
  await db.batch([
    // `+deleted`: look each copy up by path, not every live note per pair.
    db
      .prepare(
        `UPDATE notes SET source = '', title = '', tags = '', text = '', daily = NULL,
           deleted = 1, seq = 0, moved_to = pair.note
         FROM (SELECT value ->> 'copy' AS copy, value ->> 'note' AS note FROM json_each(?1)) AS pair
         WHERE notes.path = pair.copy AND +notes.deleted = 0 AND EXISTS (
           SELECT 1 FROM notes AS kept
           WHERE kept.path = pair.note AND +kept.deleted = 0 AND kept.source = notes.source
         )`,
      )
      .bind(JSON.stringify(pairs)),
    ...TABLES_BY_PATH.map((table) =>
      db.prepare(
        `UPDATE ${table} SET path = copy.moved_to FROM notes AS copy
         WHERE copy.path = ${table}.path AND copy.seq = 0 AND copy.moved_to IS NOT NULL`,
      ),
    ),
    db.prepare(`INSERT OR IGNORE INTO counters(name, value) VALUES ('copies_retired', 1)`),
  ])
}

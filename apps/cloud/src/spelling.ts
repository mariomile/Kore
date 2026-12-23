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

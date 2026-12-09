/**
 * The facts index: one row per cyber-brain fact line (a line holding
 * `[source: …]`) of every live note, with an FTS index over its path and
 * text (`schema.ts`). The brief and `facts` look topics up here in the FTS
 * index's own rowid order with a LIMIT, so a lookup reads about two rows per
 * line it returns however broad the topic is; ranking by bm25 instead scores
 * every match (a one-letter topic read the whole vault's fact notes).
 *
 * The rowid carries the order the brief wants, newest `since` first: it is
 * {@link factId}, the `since` day in the high bits, then the note write's
 * `seq` and the line's place in the note, so ties go to the newest write.
 *
 * The write batch keeps it (`NoteStore.writeManyIf`): a trigger drops a
 * note's lines on any update or delete, and the batch inserts the lines of
 * each note it wrote. Notes written before the index existed are filled
 * once, a page at a time, by {@link fillFacts}.
 */

/** The marker that makes a line a fact line, as `factsInNote` (core) checks it. */
const FACT_MARK = '[source:'

/** Fact lines indexed per note at most: the line's place takes the rowid's low 10 bits. */
const MAX_NOTE_FACTS = 1024

const SINCE_RE = /\[source:[^\]]*\bsince:\s*(\d{4}-\d{2}-\d{2})/
const DAY_MS = 86_400_000
const EPOCH = Date.UTC(2000, 0, 1)

/**
 * A fact line's rowid as SQL, from its `since` day (days since 2000, 15
 * bits), the `seq` of the write that stored it (38 bits) and its place in
 * the note (10 bits): unique per line, and descending order is newest
 * `since` first, then newest write.
 */
export function factId(day: string, seq: string, place: string): string {
  // CAST: a JS number may bind as REAL, and a REAL near 2^62 loses the low bits.
  const int = (sql: string): string => `CAST(${sql} AS INTEGER)`
  return `${int(day)} * 281474976710656 + ${int(seq)} * ${MAX_NOTE_FACTS} + ${int(place)}`
}

/** Days from 2000-01-01 to the line's `since:` date, 0 when it has none. */
function sinceDay(line: string): number {
  const since = SINCE_RE.exec(line)?.[1]
  const ms = since === undefined ? NaN : Date.parse(`${since}T00:00:00Z`)
  return Number.isNaN(ms) ? 0 : Math.min(32_767, Math.max(0, Math.floor((ms - EPOCH) / DAY_MS)))
}

/** A stored fact line: where it is and its text. */
export interface FactLine {
  path: string
  line: number
  text: string
}

/**
 * A note's fact lines as `[line, text, since day]` (lines 1-based, as
 * `factsInNote` numbers them), the first {@link MAX_NOTE_FACTS} of them.
 */
export function factLines(source: string): [number, string, number][] {
  if (!source.includes(FACT_MARK)) {
    return []
  }
  const out: [number, string, number][] = []
  for (const [index, line] of source.split(/\r?\n/).entries()) {
    if (line.includes(FACT_MARK) && out.length < MAX_NOTE_FACTS) {
      out.push([index + 1, line, sinceDay(line)])
    }
  }
  return out
}

/** Fact lines matching the FTS5 query `match` in path or text, newest `since` first. */
export async function matchingFacts(
  db: D1Database,
  match: string,
  limit: number,
): Promise<FactLine[]> {
  const { results } = await db
    .prepare(
      `SELECT f.path, f.line, f.text FROM facts_fts JOIN facts f ON f.id = facts_fts.rowid
       WHERE facts_fts MATCH ?1 ORDER BY facts_fts.rowid DESC LIMIT ?2`,
    )
    .bind(match, limit)
    .all<FactLine>()
  return results
}

/** Notes read per fill page, and pages per call: a few D1 queries per Worker isolate. */
const FILL_NOTES = 40
const FILL_PAGES = 6

/**
 * Fills the index from notes written before it existed, resuming where the
 * last call stopped (`facts_fill` holds the last note id done, -1 once
 * done), so a large vault spreads the work over a few isolates instead of
 * one request's query cap. Each page inserts only lines of notes still at
 * the version it read, and `UNIQUE(path, line)` ignores lines a concurrent
 * write already inserted, so racing a write or another isolate is safe.
 */
export async function fillFacts(db: D1Database): Promise<void> {
  let after =
    (
      await db
        .prepare(`SELECT value FROM counters WHERE name = 'facts_fill'`)
        .first<{ value: number }>()
    )?.value ?? -1
  for (let page = 0; page < FILL_PAGES && after >= 0; page += 1) {
    const { results } = await db
      .prepare(
        `SELECT id, path, version, source FROM notes
         WHERE id > ?1 AND deleted = 0 AND instr(source, '${FACT_MARK}') > 0
         ORDER BY id LIMIT ?2`,
      )
      .bind(after, FILL_NOTES)
      .all<{ id: number; path: string; version: number; source: string }>()
    const lines = results.flatMap((note) =>
      factLines(note.source).map(([line, text, day], place) => [
        note.path,
        note.version,
        line,
        text,
        day,
        place,
      ]),
    )
    const last = results.at(-1)?.id ?? after
    const next = results.length < FILL_NOTES ? -1 : last
    await db.batch([
      db
        .prepare(
          `INSERT OR IGNORE INTO facts(id, path, line, text)
           SELECT ${factId("json_extract(j.value, '$[4]')", 'n.seq', "json_extract(j.value, '$[5]')")},
             n.path, json_extract(j.value, '$[2]'), json_extract(j.value, '$[3]')
           FROM json_each(?1) AS j CROSS JOIN notes n ON n.path = json_extract(j.value, '$[0]')
           WHERE n.deleted = 0 AND n.version = json_extract(j.value, '$[1]')`,
        )
        .bind(JSON.stringify(lines)),
      db
        .prepare(`UPDATE counters SET value = ?1 WHERE name = 'facts_fill' AND value = ?2`)
        .bind(next, after),
    ])
    after = next
  }
}

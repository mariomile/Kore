/**
 * What leaves Kore Cloud with a note that became private: the versions kept of
 * it and the receipts of the writes made to it, also from before it moved to
 * where it was. A path can have held other notes, and one that moved away keeps
 * its own history. One that was deleted may be this note, written again: where
 * the note became private it goes too, since privacy wins over history, and
 * where the note was before it stays, unless the same text followed it. Workers
 * before 0.28 recorded a move as a deletion once another note took the path, so
 * what they deleted goes from every path.
 */

/** Past every id of `note_versions`. */
const NO_ID = Number.MAX_SAFE_INTEGER

/** The text that followed the version `v` at its path; the `+` keeps the planner off a walk of every id. */
const NEXT_SOURCE = `(SELECT next.source FROM note_versions next
  WHERE next.path = v.path AND +next.id > v.id ORDER BY +next.id LIMIT 1)`

/** SQL for whether `v` is the last version of a note that was deleted and that another then followed. */
const GAVE_WAY = `(v.deleted = 1 AND v.source <> ${NEXT_SOURCE}
  AND v.id > (SELECT value FROM counters WHERE name = 'versions_moved'))`

/** SQL for the id of the last version kept at `path` of those `where` holds for. */
function lastVersion(path: string, where: string): string {
  return `coalesce((SELECT max(v.id) FROM note_versions v WHERE v.path = ${path} AND ${where}), 0)`
}

/**
 * Each path the notes at the paths in `?1` were at, once they are gone from
 * there: the versions of theirs it kept have an id after `since`, the last of
 * the note there before, up to `until`, the one kept when they moved on.
 */
const PAST = `WITH RECURSIVE past(path, since, until) AS (
  SELECT notes.path, ${lastVersion('notes.path', 'v.moved_to IS NOT NULL')}, ${NO_ID}
  FROM json_each(?1) gone CROSS JOIN notes ON notes.path = gone.value WHERE notes.deleted = 1
  UNION
  SELECT moved.path, ${lastVersion('moved.path', `v.id < moved.id AND (v.moved_to IS NOT NULL OR ${GAVE_WAY})`)}, moved.id
  FROM past CROSS JOIN note_versions moved
    ON moved.moved_to = past.path AND moved.id > past.since AND moved.id < past.until
)`

/** A receipt tells which note it is of by the revision it made, and any other it names by when. */
const FORGET_RECEIPTS = `${PAST} DELETE FROM operations WHERE id IN (
  SELECT operation.id FROM past
  LEFT JOIN note_versions before ON before.id = past.since
  LEFT JOIN note_versions last ON last.id = past.until
  CROSS JOIN operations operation
  WHERE CASE WHEN operation.path = past.path
    THEN operation.revision > coalesce(before.version, 0)
      AND operation.revision <= coalesce(last.version, operation.revision)
    ELSE instr(operation.result, json_quote(past.path)) > 0
      AND operation.at > coalesce(before.replaced_at, '')
      AND operation.at <= coalesce(last.replaced_at, operation.at) END
)`

/** Why the note moved from a path is told there until another note takes it. */
const FORGET_REASONS = `${PAST} UPDATE notes SET why = NULL
  WHERE +deleted = 1 AND why IS NOT NULL AND path IN (
    SELECT path FROM past
    WHERE NOT EXISTS (SELECT 1 FROM note_versions v WHERE v.path = past.path AND v.id > past.until)
  )`

const FORGET_VERSIONS = `${PAST} DELETE FROM note_versions WHERE id IN (
  SELECT v.id FROM past CROSS JOIN note_versions v
    ON v.path = past.path AND v.id > past.since AND v.id <= past.until
)`

/**
 * Forgets the notes that were at `paths`, for a commit to run after it deletes
 * them: one still there, since its deletion lost a race, keeps everything.
 * Reads every receipt, a month of writes at most, and only for this rare change.
 */
export function purgeStatements(
  database: D1Database,
  paths: readonly string[],
): D1PreparedStatement[] {
  // The versions tell where the note was, so they go last.
  return [FORGET_RECEIPTS, FORGET_REASONS, FORGET_VERSIONS].map((statement) =>
    database.prepare(statement).bind(JSON.stringify(paths)),
  )
}

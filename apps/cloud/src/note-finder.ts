import { bareTag, typeKey } from '@kore/core/tags/type-contract'
import { hasWords, phraseOf } from './link-names'
import { frontmatterOf, NOT_A_RUN_LOG } from './schema'

/** From one day to another, both included; null leaves that end open. */
export interface DayRange {
  readonly from: string | null
  readonly to: string | null
}

/** Which notes a search looks at, as far as the database can tell. */
export interface NoteScope {
  /** Folders, or paths of notes, to look in; none means everywhere. */
  readonly in: readonly string[]
  readonly notIn: readonly string[]
  /** Tags of which a note needs one, by group: each group has to be met. */
  readonly tags: readonly (readonly string[])[]
  /** Tags of the types asked for, of which a note may have one: the caller checks that it does. */
  readonly typeTags: readonly string[]
  /** Words every note must hold in its frontmatter, as FTS5 reads them. */
  readonly frontmatter: readonly string[]
  /** Only daily notes, or none; null for both. */
  readonly daily: boolean | null
  readonly days: DayRange
  readonly updated: DayRange
}

/** What puts notes in order: the words they match, the paths asked for, or their last change. */
export type NoteOrder =
  | { readonly by: 'match'; readonly query: string }
  | { readonly by: 'path'; readonly paths: readonly string[] }
  | { readonly by: 'newest' }

/** A note a search came across. */
export interface FoundNote {
  readonly path: string
  readonly title: string
  /** Separated by spaces. */
  readonly tags: string
  readonly daily: string | null
  readonly updatedAt: string
  /** The YAML between its fences, or ''. */
  readonly frontmatter: string
  /** The passage that matches, each word that does between {@link MARK_START} and {@link MARK_END}. */
  readonly passage: string
  readonly isInTitle: number
  readonly isInTags: number
}

export const MARK_START = '\u{2}'
export const MARK_END = '\u{3}'

/**
 * Title, then tags, then body. FTS5 sorts by its own `rank` and hands the
 * notes over one by one, so a page reads no more notes than it goes through; a
 * `bm25()` sort would read every match (D1 bills rows read). CROSS JOIN keeps
 * the matches outer.
 */
export const RANK = 'bm25(10.0, 5.0, 1.0)'

/** Words around a match. */
const PASSAGE_WORDS = 16

/** A memory's transit: agents' notes to be filed, each told again where it belongs. */
const TRANSIT = '*/memory/inbox/*'

/** Folders with a memory's machinery, left out unless a search asks to look inside them. */
const MACHINERY = [
  { folder: '/runs/', isOut: `n.${NOT_A_RUN_LOG}` },
  { folder: '/memory/inbox/', isOut: `n.path NOT GLOB '${TRANSIT}'` },
]

/** The FTS5 query for notes with any of `tags`: `a/b` is two words in a row, so more may match. */
function tagQuery(tags: readonly string[]): string {
  return `tags : (${tags.map((tag) => phraseOf(typeKey(tag))).join(' OR ')})`
}

/** Collects a statement's values, each under the `?N` it goes by. */
class Values {
  readonly all: (string | number)[] = []

  add(value: string | number): string {
    this.all.push(value)
    return `?${this.all.length}`
  }
}

/** SQL for a note at `place`, a folder or the path of a note. */
function isAt(place: string, values: Values): string {
  return place.endsWith('.md')
    ? `n.path = ${values.add(place)}`
    : `(n.path >= ${values.add(`${place}/`)} AND n.path < ${values.add(`${place}0`)})`
}

/** SQL for a note tagged `tag`, or with a tag under it, exactly: the index alone also takes `x/tag`. */
function isTagged(tag: string, values: Values): string {
  const key = typeKey(tag)
  // SQLite folds ASCII capitals alone; for the rest the index's word stands.
  if (/\P{ASCII}/u.test(bareTag(tag))) {
    return '1'
  }
  const bound = values.add(` ${key}`)
  const tags = `' ' || lower(n.tags)`
  return `(instr(${tags} || ' ', ${bound} || ' ') > 0 OR instr(${tags}, ${bound} || '/') > 0)`
}

function inRange(column: string, { from, to }: DayRange, values: Values): string[] {
  return [
    ...(from === null ? [] : [`${column} >= ${values.add(from)}`]),
    // A time of the last day is past the day alone, and before what follows it.
    ...(to === null ? [] : [`${column} < ${values.add(`${to}~`)}`]),
  ]
}

/** `scope` as SQL conditions on `n`. */
function conditions(scope: NoteScope, values: Values): string[] {
  const groups = scope.tags.filter((tags) => tags.length > 0)
  const looksIn = (folder: string): boolean =>
    scope.in.some((place) => `/${place}/`.includes(folder))
  return [
    ...(scope.in.length === 0
      ? []
      : [`(${scope.in.map((place) => isAt(place, values)).join(' OR ')})`]),
    ...scope.notIn.map((place) => `NOT ${isAt(place, values)}`),
    ...MACHINERY.filter(({ folder }) => !looksIn(folder)).map(({ isOut }) => isOut),
    ...(groups.length === 0 && scope.typeTags.length === 0
      ? []
      : [
          `n.id IN (SELECT rowid FROM notes_fts WHERE notes_fts MATCH ${values.add(
            [...groups, ...(scope.typeTags.length === 0 ? [] : [scope.typeTags])]
              .map((tags) => `(${tagQuery(tags)})`)
              .join(' AND '),
          )})`,
        ]),
    ...groups.map((tags) => `(${tags.map((tag) => isTagged(tag, values)).join(' OR ')})`),
    ...(scope.frontmatter.length === 0
      ? []
      : [
          `n.id IN (SELECT rowid FROM notes_meta WHERE notes_meta MATCH ${values.add(
            scope.frontmatter.join(' AND '),
          )})`,
        ]),
    ...(scope.daily === null ? [] : [`n.daily IS ${scope.daily ? 'NOT ' : ''}NULL`]),
    ...inRange('n.daily', scope.days, values),
    ...inRange('n.updated_at', scope.updated, values),
  ]
}

/** Whether an index tells the notes of `scope` from the rest. */
function isNarrowed({ in: places, tags, typeTags, frontmatter, daily }: NoteScope): boolean {
  return (
    daily === true || [places, tags.flat(), typeTags, frontmatter].some((asked) => asked.length > 0)
  )
}

const COLUMNS = `n.path, n.title, n.tags, n.daily, n.updated_at AS updatedAt,
  ${frontmatterOf('n.source')} AS frontmatter`

const NO_MATCH = `'' AS passage, 0 AS isInTitle, 0 AS isInTags`

/** Notes by what they hold and what they are, a page at a time (`NoteStore.find`). */
export class NoteFinder {
  readonly #db: D1Database

  constructor(db: D1Database) {
    this.#db = db
  }

  /** Up to `limit` live notes in `scope` and in `order`, after the first `offset`. */
  async page(
    order: NoteOrder,
    scope: NoteScope,
    offset: number,
    limit: number,
  ): Promise<FoundNote[]> {
    const values = new Values()
    const where = conditions(scope, values)
    const isMarked = (column: number): string =>
      `instr(highlight(notes_fts, ${column}, char(2), ''), char(2)) > 0`
    const select = (): string => {
      if (order.by === 'match') {
        const all = [
          `notes_fts MATCH ${values.add(order.query)}`,
          `notes_fts.rank MATCH '${RANK}'`,
          'n.deleted = 0',
          ...where,
        ]
        return `SELECT ${COLUMNS},
            snippet(notes_fts, 2, char(2), char(3), '…', ${PASSAGE_WORDS}) AS passage,
            ${isMarked(0)} AS isInTitle, ${isMarked(1)} AS isInTags
          FROM notes_fts CROSS JOIN notes n ON n.id = notes_fts.rowid
          WHERE ${all.join(' AND ')} ORDER BY notes_fts.rank`
      }
      if (order.by === 'path') {
        const paths = order.paths.map((path) => values.add(path)).join(', ')
        return `SELECT ${COLUMNS}, substr(n.text, 1, 100) AS passage, 1 AS isInTitle, 0 AS isInTags
          FROM notes n WHERE ${[`n.path IN (${paths})`, '+n.deleted = 0', ...where].join(' AND ')}
          ORDER BY n.path`
      }
      // `+` keeps the planner off the index of dates when there is a narrower
      // one: it would walk every live note for the few asked for.
      const isNarrow = isNarrowed(scope)
      const deleted = isNarrow ? '+n.deleted = 0' : 'n.deleted = 0'
      return `SELECT ${COLUMNS}, ${NO_MATCH} FROM notes n
        WHERE ${[deleted, ...where].join(' AND ')} ORDER BY ${isNarrow ? '+' : ''}n.updated_at DESC, n.id DESC`
    }
    const { results } = await this.#db
      .prepare(`${select()} LIMIT ${values.add(limit)} OFFSET ${values.add(offset)}`)
      .bind(...values.all)
      .all<FoundNote>()
    return results
  }

  /** The first `length` characters of those of `paths` with more than `over`. */
  async long(
    paths: readonly string[],
    over: number,
    length: number,
  ): Promise<ReadonlyMap<string, string>> {
    if (paths.length === 0) {
      return new Map()
    }
    const { results } = await this.#db
      .prepare(
        `SELECT path, substr(source, 1, ?2) AS source FROM notes
         WHERE path IN (${paths.map((_, index) => `?${index + 3}`).join(', ')})
         AND +deleted = 0 AND length(source) > ?1`,
      )
      .bind(over, length, ...paths)
      .all<{ path: string; source: string }>()
    return new Map(results.map(({ path, source }) => [path, source]))
  }

  /** Those of `folders` that hold no live note. */
  async empty(folders: readonly string[]): Promise<string[]> {
    if (folders.length === 0) {
      return []
    }
    const found = await this.#db.batch<{ path: string }>(
      folders.map((folder) => {
        const values = new Values()
        const where = isAt(folder, values)
        return this.#db
          .prepare(`SELECT n.path FROM notes n WHERE ${where} AND +n.deleted = 0 LIMIT 1`)
          .bind(...values.all)
      }),
    )
    return folders.filter((_, index) => found[index]?.results.length === 0)
  }

  /** The number of the vault's last write. */
  async lastWrite(): Promise<number> {
    const row = await this.#db
      .prepare(`SELECT value FROM counters WHERE name = 'seq'`)
      .first<{ value: number }>()
    return row?.value ?? 0
  }
}

/** `text` as words FTS5 finds in a row in some frontmatter; null when it has none. */
export function frontmatterPhrase(text: string): string | null {
  return hasWords(text) ? phraseOf(text) : null
}

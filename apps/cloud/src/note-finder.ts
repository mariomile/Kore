import { getVaultLayout } from '@kore/core/graph/vault-layout'
import type { PropertyCondition } from '@kore/core/tags/property-test'
import { tagsOfType, type TypeDefinitions } from '@kore/core/tags/type-contract'
import { folderRange, linkedColumns, type LinkedNote } from './linked-notes'
import { NOT_A_RUN_LOG } from './schema'
import { anyTag, propertyWords } from './search-words'

/** From one day to another, both included; null leaves that end open. */
export interface DayRange {
  readonly from: string | null
  readonly to: string | null
}

/** What to look for, and among which notes. */
export interface SearchRequest {
  /** '' lists every note the rest lets through, newest first. */
  readonly query: string
  /** Folders, or paths of notes, to look in; none means everywhere. */
  readonly in: readonly string[]
  readonly notIn: readonly string[]
  /** Types of which a note needs one, by their keys. */
  readonly types: readonly string[]
  /** Tags of which a note needs one, by group: each group has to be met. */
  readonly tags: readonly (readonly string[])[]
  readonly properties: readonly PropertyCondition[]
  /** Daily notes and others, no daily, or only the dailies of some days. */
  readonly daily: 'any' | 'none' | DayRange
  readonly updated: DayRange
}

/** What puts notes in order: the words they match, their paths, or their last change. */
export type NoteOrder =
  | { readonly by: 'match'; readonly query: string }
  | { readonly by: 'path'; readonly paths: readonly string[] }
  | { readonly by: 'newest' }

/** A note a search came across. */
export interface FoundNote extends LinkedNote {
  /** The passage that matches, or the first words. */
  readonly passage: string
  readonly isInTitle: number
  readonly isInTags: number
}

/** Opens each word that matches in a passage, which `''` closes. */
export const MARK = '\u{2}'

/**
 * Title, then tags, then body. FTS5 sorts by its own `rank` and hands the
 * notes over one by one, so a page reads no more notes than it goes through; a
 * `bm25()` sort would read every match (D1 bills rows read). CROSS JOIN keeps
 * the matches outer.
 */
export const RANK = 'bm25(10.0, 5.0, 1.0)'

/** Words around a match. */
const PASSAGE_WORDS = 16

/** Folders left out unless a search asks to look inside them: how their paths read, and what leaves them out. */
const LEFT_OUT = [
  { folder: '/runs/', condition: `n.${NOT_A_RUN_LOG}` },
  // A memory's transit: agents' notes to be filed, each told again where it belongs.
  { folder: '/memory/inbox/', condition: `n.path NOT GLOB '*/memory/inbox/*'` },
]

/** Collects a statement's values, each under the `?N` it goes by: D1 binds 100 at most. */
class Values {
  readonly all: (string | number)[] = []

  add(value: string | number): string {
    this.all.push(value)
    return `?${this.all.length}`
  }

  /** A list of any length as one value. */
  addList(list: readonly string[]): string {
    return `(SELECT value FROM json_each(${this.add(JSON.stringify(list))}))`
  }
}

/** SQL for a note at any of `places`, folders or paths of notes. */
function isAtAny(places: readonly string[], values: Values): string {
  // Accents reach Kore Cloud as the device's disk spells them, which may be either way.
  const spelled = places.flatMap((place) => [
    ...new Set([place.normalize('NFC'), place.normalize('NFD')]),
  ])
  const tests = spelled.map((place) => {
    const [start, end] = folderRange(place)
    return place.endsWith('.md')
      ? `n.path = ${values.add(place)}`
      : `(n.path >= ${values.add(start)} AND n.path < ${values.add(end)})`
  })
  return `(${tests.join(' OR ')})`
}

function isInRange(column: string, { from, to }: DayRange, values: Values): string[] {
  return [
    ...(from === null ? [] : [`${column} >= ${values.add(from)}`]),
    // A time of the last day is past the day alone, and before what follows it.
    ...(to === null ? [] : [`${column} < ${values.add(`${to}~`)}`]),
  ]
}

/** SQL for the notes a full-text `index` finds with `query`. */
function isMatched(index: string, query: string, values: Values): string {
  return `n.id IN (SELECT rowid FROM ${index} WHERE ${index} MATCH ${values.add(query)})`
}

/**
 * What `request` asks but for its query, as SQL conditions on `n`. Of tags,
 * types and properties the indexes know the words alone: `isAsked`
 * (`note-filter.ts`) tells whether a note has them.
 */
function conditions(request: SearchRequest, types: TypeDefinitions, values: Values): string[] {
  const { daily, properties, updated } = request
  const looksIn = (folder: string): boolean =>
    request.in.some((place) => `/${place}/`.includes(folder))
  const templates = getVaultLayout().templatesFolder
  const tagGroups = [
    ...request.tags,
    request.types.flatMap((type) => tagsOfType(types, type)),
  ].filter((tags) => tags.length > 0)
  const inFrontmatter = propertyWords(properties)
  return [
    ...(request.in.length === 0 ? [] : [isAtAny(request.in, values)]),
    ...(request.notIn.length === 0 ? [] : [`NOT ${isAtAny(request.notIn, values)}`]),
    ...LEFT_OUT.filter(({ folder }) => !looksIn(folder)).map(({ condition }) => condition),
    ...(looksIn(`/${templates}/`) ? [] : [`NOT ${isAtAny([templates], values)}`]),
    ...(tagGroups.length === 0
      ? []
      : [
          isMatched(
            'notes_fts',
            tagGroups.map((tags) => `(${anyTag(tags)})`).join(' AND '),
            values,
          ),
        ]),
    ...(inFrontmatter === null ? [] : [isMatched('notes_meta', inFrontmatter, values)]),
    ...(daily === 'any' ? [] : [`n.daily IS ${daily === 'none' ? '' : 'NOT '}NULL`]),
    ...(typeof daily === 'string' ? [] : isInRange('n.daily', daily, values)),
    ...isInRange('n.updated_at', updated, values),
  ]
}

/** Whether an index tells the notes `request` asks for from the rest. */
function isNarrow({ in: places, tags, types, properties, daily }: SearchRequest): boolean {
  return (
    typeof daily === 'object' ||
    [places, tags.flat(), types, properties].some((asked) => asked.length > 0)
  )
}

function isMarked(column: number): string {
  return `instr(highlight(notes_fts, ${column}, char(2), ''), char(2)) > 0`
}

/** Notes by what they hold and what they are, a page at a time (`NoteStore.find`). */
export class NoteFinder {
  readonly #db: D1Database

  constructor(db: D1Database) {
    this.#db = db
  }

  /**
   * Up to `limit` live notes in `order`, after the first `offset`: those
   * `request` asks for, and a few whose words only read like it.
   */
  async page(
    order: NoteOrder,
    request: SearchRequest,
    types: TypeDefinitions,
    offset: number,
    limit: number,
  ): Promise<FoundNote[]> {
    const values = new Values()
    const where = conditions(request, types, values)
    const select = (): string => {
      if (order.by === 'match') {
        const all = [
          `notes_fts MATCH ${values.add(order.query)}`,
          `notes_fts.rank MATCH '${RANK}'`,
          'n.deleted = 0',
          ...where,
        ]
        return `SELECT ${linkedColumns('n')},
            snippet(notes_fts, 2, char(2), '', '…', ${PASSAGE_WORDS}) AS passage,
            ${isMarked(0)} AS isInTitle, ${isMarked(1)} AS isInTags
          FROM notes_fts CROSS JOIN notes n ON n.id = notes_fts.rowid
          WHERE ${all.join(' AND ')} ORDER BY notes_fts.rank`
      }
      if (order.by === 'path') {
        const all = [`n.path IN ${values.addList(order.paths)}`, '+n.deleted = 0', ...where]
        return `SELECT ${linkedColumns('n')}, substr(n.text, 1, 100) AS passage,
            0 AS isInTitle, 0 AS isInTags
          FROM notes n WHERE ${all.join(' AND ')} ORDER BY n.path`
      }
      // `+` keeps the planner off the index of dates when there is a narrower
      // one: it would walk every live note for the few asked for.
      const skip = isNarrow(request) ? '+' : ''
      return `SELECT ${linkedColumns('n')}, '' AS passage, 0 AS isInTitle, 0 AS isInTags
        FROM notes n WHERE ${[`${skip}n.deleted = 0`, ...where].join(' AND ')}
        ORDER BY ${skip}n.updated_at DESC, n.id DESC`
    }
    const { results } = await this.#db
      .prepare(`${select()} LIMIT ${values.add(limit)} OFFSET ${values.add(offset)}`)
      .bind(...values.all)
      .all<FoundNote>()
    return results
  }

  /** Those of `folders` without a live note in them. */
  async emptyAmong(folders: readonly string[]): Promise<string[]> {
    if (folders.length === 0) {
      return []
    }
    const found = await this.#db.batch<{ path: string }>(
      folders.map((folder) => {
        const values = new Values()
        const where = isAtAny([folder], values)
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

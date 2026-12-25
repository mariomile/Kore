import { hasWords, phraseOf } from './link-names'
import { FILE_NAME, frontmatterOf } from './schema'

/** A note at the other end of a link: what it is, without its body. */
export interface LinkedNote {
  path: string
  title: string
  /** Its tags, separated by spaces. */
  tags: string
  daily: string | null
  updatedAt: string
  /** The YAML between its fences, or ''. */
  frontmatter: string
}

/** A note that links to another; `isInText` when its text does, not only its properties. */
export interface LinkingNote extends LinkedNote {
  isInText: boolean
}

const LINKED_COLUMNS = `path, title, tags, daily, updated_at AS updatedAt,
  ${frontmatterOf('source')} AS frontmatter`

/**
 * A note's text with every way to end a link's target made one (`]]`), so
 * `[[Plan|x]]`, `[[Plan#Goals]]` and `[[Plan.md]]` all hold `[[plan]]`, and
 * `[[Planning]]` does not. Spaces and Markdown's escapes go too.
 */
function linkTextOf(column: string): string {
  return [
    ['\\', ''],
    [' ', ''],
    ['|', ']]'],
    ['#', ']]'],
    ['.md]]', ']]'],
    ['[[/', '[['],
  ].reduce((text, [from, to]) => `replace(${text}, '${from}', '${to}')`, `lower(${column})`)
}

/** `target` as {@link linkTextOf} spells a link to it: SQLite's `lower` folds ASCII capitals only. */
function linkText(target: string): string {
  const folded = target.replaceAll(/[A-Z]/g, (letter) => letter.toLowerCase())
  return `[[${folded.replaceAll(/[\\ ]/g, '')}]]`
}

/** `?1, ?2, …` for a list bound as parameters. */
function parameters(values: readonly unknown[]): string {
  return values.map((_, index) => `?${index + 1}`).join(', ')
}

/** What following links needs from the vault, every query on an index (`NoteStore.links`). */
export class LinkedNotes {
  readonly #db: D1Database

  constructor(db: D1Database) {
    this.#db = db
  }

  /**
   * The live notes at any of `paths`, and those titled as one of `names` or in
   * a file called so (at most 40 of each). May return more than was asked for:
   * SQLite folds ASCII capitals alone, so the caller compares with foldKey.
   */
  async named(paths: readonly string[], names: readonly string[]): Promise<LinkedNote[]> {
    const accented = names.filter((name) => /\P{ASCII}/u.test(name) && hasWords(name))
    // One lookup per index: an empty `IN ()` would walk the whole one it names.
    const lookups: [where: string, values: readonly string[]][] = [
      ['path IN', paths],
      ['title COLLATE NOCASE IN', names],
      [`${FILE_NAME} COLLATE NOCASE IN`, names.map((name) => `${name}.md`)],
    ]
    const queries = lookups
      .filter(([, values]) => values.length > 0)
      .map(([where, values]) =>
        this.#db
          .prepare(
            `SELECT ${LINKED_COLUMNS} FROM notes WHERE ${where} (${parameters(values)}) AND +deleted = 0`,
          )
          .bind(...values),
      )
    if (accented.length > 0) {
      queries.push(
        this.#db
          .prepare(
            `SELECT ${LINKED_COLUMNS} FROM notes WHERE id IN (
               SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?1 LIMIT 200
             ) AND +deleted = 0`,
          )
          .bind(`title : (${accented.map((name) => `^${phraseOf(name)}`).join(' OR ')})`),
      )
    }
    const found = await Promise.all(queries.map(async (query) => await query.all<LinkedNote>()))
    return [
      ...new Map(found.flatMap(({ results }) => results).map((note) => [note.path, note])).values(),
    ]
  }

  /** Live notes whose frontmatter has a word starting with any of `keys` and holds any of `phrases` (at most 100). */
  async withProperty(keys: readonly string[], phrases: readonly string[]): Promise<LinkedNote[]> {
    const searchable = [...new Set(phrases)].filter(hasWords)
    if (searchable.length === 0) {
      return []
    }
    const { results } = await this.#db
      .prepare(
        `SELECT ${LINKED_COLUMNS} FROM notes WHERE id IN (
           SELECT rowid FROM notes_meta WHERE notes_meta MATCH ?1 LIMIT 100
         ) AND +deleted = 0`,
      )
      .bind(
        `(${keys.map((key) => `${key}*`).join(' OR ')}) AND (${searchable.map(phraseOf).join(' OR ')})`,
      )
      .all<LinkedNote>()
    return results
  }

  /**
   * Live notes with a `[[link]]` to any of `targets` (paths without `.md`, or
   * names), newest first: found through the full-text indexes, never by a walk
   * of the vault, and returned without their text. With `relation`, only notes
   * whose frontmatter holds the name of that property too.
   */
  async linkingTo(
    targets: readonly string[],
    relation: string | null,
    limit: number,
  ): Promise<LinkingNote[]> {
    const searchable = targets.filter(hasWords)
    if (searchable.length === 0) {
      return []
    }
    const phrases = searchable.map(phraseOf).join(' OR ')
    // A relation is a property: only without one are the texts searched too.
    const inText =
      relation === null
        ? ` UNION SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?${searchable.length + 3}`
        : ''
    const isLinked = (column: string): string =>
      searchable.map((_, index) => `instr(${column}, ?${index + 3}) > 0`).join(' OR ')
    const { results } = await this.#db
      .prepare(
        // The newest are picked first, so only their texts are read a second time.
        `SELECT path, title, tags, daily, updatedAt, frontmatter, (${isLinked('body')}) AS isInText FROM (
           SELECT ${LINKED_COLUMNS},
             ${linkTextOf(`substr(source, length(${frontmatterOf('source')}) + 4)`)} AS body
           FROM notes WHERE id IN (
             SELECT id FROM (
               SELECT id, updated_at, ${linkTextOf('source')} AS whole FROM notes WHERE id IN (
                 SELECT rowid FROM notes_meta WHERE notes_meta MATCH ?1${inText}
               ) AND +deleted = 0
             ) WHERE ${isLinked('whole')} ORDER BY updated_at DESC LIMIT ?2
           )
         ) ORDER BY updatedAt DESC`,
      )
      .bind(
        relation === null ? phrases : `(${phrases}) AND ${phraseOf(relation)}`,
        limit,
        ...searchable.map(linkText),
        ...(relation === null ? [`text : (${phrases})`] : []),
      )
      .all<LinkedNote & { isInText: number }>()
    return results.map((note) => ({ ...note, isInText: note.isInText === 1 }))
  }
}

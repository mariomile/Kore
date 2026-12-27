import { WORKER_VERSION } from '@kore/core/cloud/worker-version'
import { TAGS_DIR } from '@kore/core/graph/paths'
import { decodeTagTypeJson, encodeTagTypeJson } from '@kore/core/tags/tag-type'
import {
  readTypeDefinition,
  type TypeDefinition,
  typeDefinitions,
  type TypeDefinitions,
  typeKey,
} from '@kore/core/tags/type-contract'
import { z } from 'zod'
import { before, keep, kept } from './cache'
import { hasWords, phraseOf } from './link-names'
import type { LinkedNote } from './linked-notes'
import { frontmatterOf } from './schema'

/** Notes read to tell how a tag is spelled. */
const SPELLING_NOTES = 30

/** How long the spelling of the types' names is reused: a day. */
const SPELLINGS_EVERY_MS = 24 * 60 * 60_000

/** Definition notes read; far beyond any vault's number of types. */
const MAX_DEFINITIONS = 300

/** Definitions read before what they say is kept, so a request cut short leaves its work behind. */
const READ_AT_ONCE = 5

/** What the `cache` table keeps of the notes in `tags/`. */
const keptTypesSchema = z.object({
  /** The Worker that read them: another may read them otherwise. */
  worker: z.literal(WORKER_VERSION),
  notes: z.array(
    z.object({
      path: z.string(),
      version: z.number(),
      /** The type the note defines, with its own fields; null when it defines none. */
      definition: z
        .object({
          key: z.string(),
          name: z.string(),
          description: z.string().nullable(),
          aliases: z.array(z.string()),
          type: z.string(),
        })
        .nullable(),
    }),
  ),
  /** How notes spell the types whose definition doesn't say, by key. */
  spellings: z.record(z.string(), z.string()).nullable(),
})

/** A note in `tags/`, read. */
interface DefinitionNote {
  readonly path: string
  readonly version: number
  readonly definition: TypeDefinition | null
}

/** What was kept, by the path of its note; nothing when it is not what this Worker keeps. */
function readKept(value: string | undefined): {
  notes: Map<string, DefinitionNote>
  spellings: Readonly<Record<string, string>> | null
} {
  const { data } = keptTypesSchema.safeParse(value === undefined ? null : JSON.parse(value))
  const notes = (data?.notes ?? []).map(({ path, version, definition }) => {
    const read =
      definition === null
        ? null
        : { ...definition, path, version, type: decodeTagTypeJson(definition.type) }
    return [path, { path, version, definition: read }] as const
  })
  return { notes: new Map(notes), spellings: data?.spellings ?? null }
}

/** A tag as the full-text index finds it: `a/b` is the two words in a row, so callers compare the tag itself. */
function tagMatch(tags: readonly string[]): string {
  return `tags : (${tags.map((tag) => phraseOf(typeKey(tag))).join(' OR ')})`
}

/** The spelling most of `lines` (notes' tags, separated by spaces) use for the tag `key`. */
function usualSpelling(lines: readonly string[], key: string): string | null {
  const counts = new Map<string, number>()
  for (const tag of lines.flatMap((line) => line.split(' '))) {
    if (typeKey(tag) === key) {
      counts.set(tag, (counts.get(tag) ?? 0) + 1)
    }
  }
  const [usual] = [...counts].sort(
    ([left, leftCount], [right, rightCount]) => rightCount - leftCount || (left < right ? -1 : 1),
  )
  return usual?.[0] ?? null
}

/** The tags the notes carry and the types `tags/` makes of them (`NoteStore.tags`). */
export class TagUse {
  readonly #db: D1Database
  readonly #now: () => string

  constructor(db: D1Database, now: () => string) {
    this.#db = db
    this.#now = now
  }

  /**
   * The types the notes in `tags/` define, as they are now. Reading ten
   * definitions takes more CPU than Cloudflare's free plan gives a request, so
   * what each says is kept until it changes.
   */
  async types(): Promise<TypeDefinitions> {
    const [{ results: live }, row] = await Promise.all([
      this.#db
        .prepare(
          `SELECT path, version FROM notes WHERE path >= '${TAGS_DIR}/' AND path < '${TAGS_DIR}0'
           AND +deleted = 0 ORDER BY path LIMIT ${MAX_DEFINITIONS}`,
        )
        .all<{ path: string; version: number }>(),
      kept(this.#db, 'types'),
    ])
    const { notes, spellings } = readKept(row?.value)
    const stale = live.filter(({ path, version }) => notes.get(path)?.version !== version)
    for (let index = 0; index < stale.length; index += READ_AT_ONCE) {
      for (const note of await this.#definitions(stale.slice(index, index + READ_AT_ONCE))) {
        notes.set(note.path, note)
      }
      await this.#keepTypes([...notes.values()], null)
    }
    const definitions = live.flatMap(({ path }) => notes.get(path)?.definition ?? [])
    const isSpelled =
      spellings !== null &&
      stale.length === 0 &&
      row !== null &&
      row.at > before(this.#now(), SPELLINGS_EVERY_MS)
    const names = isSpelled ? spellings : await this.#spellings(definitions)
    if (!isSpelled) {
      const current = live.flatMap(({ path }) => notes.get(path) ?? [])
      await this.#keepTypes(current, names)
    }
    return typeDefinitions(
      definitions.map((definition) => ({
        ...definition,
        name: names[definition.key] ?? definition.name,
      })),
    )
  }

  async #definitions(notes: readonly { path: string }[]): Promise<DefinitionNote[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT path, version, source FROM notes
         WHERE path IN (${notes.map((_, index) => `?${index + 1}`).join(', ')}) AND +deleted = 0`,
      )
      .bind(...notes.map(({ path }) => path))
      .all<{ path: string; version: number; source: string }>()
    return results.map((note) => ({
      path: note.path,
      version: note.version,
      definition: readTypeDefinition(note),
    }))
  }

  async #keepTypes(
    notes: readonly DefinitionNote[],
    spellings: Readonly<Record<string, string>> | null,
  ): Promise<void> {
    const value: z.input<typeof keptTypesSchema> = {
      worker: WORKER_VERSION,
      notes: notes.map(({ path, version, definition }) => ({
        path,
        version,
        definition:
          definition === null
            ? null
            : {
                key: definition.key,
                name: definition.name,
                description: definition.description,
                aliases: [...definition.aliases],
                type: encodeTagTypeJson({ ...definition.type, views: [] }),
              },
      })),
      spellings,
    }
    try {
      await keep(this.#db, 'types', { value: JSON.stringify(value), at: this.#now() })
    } catch (cause) {
      // Reading a note goes on without it, on a day whose writes are spent.
      console.warn('Types not kept:', cause)
    }
  }

  /** How notes spell the types whose definition says no more than the key: `concept` may be written `Concept`. */
  async #spellings(definitions: readonly TypeDefinition[]): Promise<Record<string, string>> {
    const keys = definitions.filter(({ key, name }) => name === key).map(({ key }) => key)
    if (keys.length === 0) {
      return {}
    }
    const found = await this.#db.batch<{ tags: string }>(
      keys.map((key) =>
        this.#db
          .prepare(
            `SELECT n.tags FROM (
               SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?1 LIMIT ?2
             ) hits CROSS JOIN notes n ON n.id = hits.rowid WHERE n.deleted = 0`,
          )
          .bind(tagMatch([key]), SPELLING_NOTES),
      ),
    )
    return Object.fromEntries(
      keys.flatMap((key, index) => {
        const lines = found[index]?.results.map(({ tags }) => tags) ?? []
        const usual = usualSpelling(lines, key)
        return usual === null ? [] : [[key, usual]]
      }),
    )
  }

  /**
   * Live notes that may carry one of `tags` (null: any at all) and hold any word of `query`,
   * best title match first. The caller checks the tag itself.
   */
  async notesWith(
    tags: readonly string[] | null,
    query: string,
    limit: number,
  ): Promise<LinkedNote[]> {
    const words = (query.match(/[\p{L}\p{N}]+/gu) ?? []).filter(hasWords)
    if (tags?.length === 0 || words.length === 0) {
      return []
    }
    const inText = `{title text} : (${words.map((word) => `"${word}"*`).join(' OR ')})`
    const { results } = await this.#db
      .prepare(
        `SELECT n.path, n.title, n.tags, n.daily, n.updated_at AS updatedAt,
           ${frontmatterOf('n.source')} AS frontmatter
         FROM (
           SELECT rowid, rank FROM notes_fts
           WHERE notes_fts MATCH ?1 AND rank MATCH 'bm25(10.0, 0.0, 1.0)' ORDER BY rank LIMIT ?2
         ) hits CROSS JOIN notes n ON n.id = hits.rowid
         WHERE n.deleted = 0 ORDER BY hits.rank`,
      )
      .bind(tags === null ? inText : `(${tagMatch(tags)}) AND (${inText})`, limit)
      .all<LinkedNote>()
    return results
  }
}

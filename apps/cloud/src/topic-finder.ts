import { BRIEF_EPISODES, BRIEF_NOTES, type BriefNote } from '@kore/core/cyber-brain/brief'
import type { MemoryNote } from '@kore/core/cyber-brain/memory-notes'
import { ENOUGH, onTopic, type TopicWord } from '@kore/core/cyber-brain/topic'
import { getVaultLayout } from '@kore/core/graph/vault-layout'
import { phraseOf } from './link-names'
import { frontmatterOf, NOT_A_RUN_LOG } from './schema'
import { isAt, isAtAny, spellingsOf, Values } from './sql-values'

/**
 * What of a memory may be on a topic, found by the database alone: a note is
 * handed over only when it is among the closest. The rules of core
 * (`cyber-brain/topic.ts`) then say what is on it, line by line. No note here is
 * private: the store takes none (`note-guard.ts`, `sync.ts`).
 *
 * D1 bills every row a statement reads, and a common word is in most notes. An
 * index gives its best matches without reading the others, so the words are
 * counted only in those.
 */

/** The notes with facts that may be on a topic, each with its fact lines alone. */
export interface FactNotes {
  readonly notes: readonly MemoryNote[]
  /** There are more notes, further from the topic. */
  readonly hasMore: boolean
}

/** What a memory holds on a topic, for a brief. */
export interface RelatedNotes {
  readonly episodes: readonly MemoryNote[]
  readonly decisions: readonly MemoryNote[]
  readonly notes: readonly BriefNote[]
  readonly facts: FactNotes
}

/** Where facts are never looked for, like the kit (SPEC 7): what is old, waiting or an example. */
const NOT_FACTS = ['archive', 'runs', 'memory/inbox', 'skills']

/** Best matches of one index that are looked at, and of them the most whose words are counted. */
const MAX_MATCHES = 2000
const MAX_COUNTED = 300

/** Newest notes of a folder whose words are counted, however far from the topic an index puts them. */
const MAX_NEWEST = 500

/** Notes read for their fact lines, and characters of these: a Worker has 10 ms to read them. */
const MAX_FACT_NOTES = 100
const MAX_FACT_CHARS = 80_000

/** Decisions read for their state and title. */
const MAX_DECISIONS = 60

/** Of a decision, what follows its frontmatter up to its title and a little more. */
const DECISION_HEAD = 400

/** A full-text index a word is looked for in, and the FTS5 query for it. */
interface WordIndex {
  readonly table: 'notes_fts' | 'notes_about' | 'notes_facts'
  readonly queryOf: (word: TopicWord) => string
  /** For the words of a path: a folder whose own name says nothing of the notes in it. */
  readonly inFolder?: string
}

/** The closest notes for one part of the answer. */
interface Part {
  readonly indexes: readonly WordIndex[]
  /** Where the path of a note is among the words, when that makes it closer. */
  readonly named?: WordIndex
  /** SQL over `n`, a live note. */
  readonly where: string
  /** The newest by path come first, so these are looked at whether or not they are the closest. */
  readonly startsAtNewest?: true
  /** SQL over `held`, `isNamed`, `changed` and `path`. */
  readonly order: string
  readonly limit: number
  /** SQL over `n`. */
  readonly text: string
  /** Half of the words are enough, rather than most. */
  readonly takesHalf?: true
}

/** One of the closest notes. */
interface CloseNote {
  readonly path: string
  readonly day: string
  /** It holds every word. */
  readonly isWhole: number
  readonly text: string
}

function isIn(text: string, word: TopicWord): boolean {
  return onTopic([text], (item) => item, [word]).length > 0
}

function matchOf({ text, endings }: TopicWord): string {
  return endings === null
    ? `${phraseOf(text)}*`
    : `(${endings.map((ending) => phraseOf(`${text}${ending}`)).join(' OR ')})`
}

/** The columns of an index that hold a word. */
function wordIn(
  table: WordIndex['table'],
  columns: readonly string[],
  inFolder?: string,
): WordIndex {
  return {
    table,
    queryOf: (word) => `{${columns.join(' ')}} : ${matchOf(word)}`,
    ...(inFolder === undefined ? {} : { inFolder }),
  }
}

/** Memory left to be looked for in `system`. */
function factsPart(system: string, values: Values): Part {
  const left = NOT_FACTS.map((folder) => `${system}/${folder}`)
  const named = wordIn('notes_facts', ['path'], system)
  return {
    indexes: [wordIn('notes_facts', ['said']), named],
    named,
    where: `NOT ${isAtAny('n.path', left, values)}`,
    order: 'held DESC, isNamed DESC, changed DESC, path',
    limit: MAX_FACT_NOTES + 1,
    text: `(SELECT lines FROM notes_facts WHERE rowid = n.id)`,
    takesHalf: true,
  }
}

function episodesPart(episodes: string, values: Values): Part {
  return {
    indexes: [wordIn('notes_fts', ['title', 'text'])],
    where: isAtAny('n.path', [episodes], values),
    startsAtNewest: true,
    order: 'held DESC, path DESC',
    limit: BRIEF_EPISODES,
    text: 'n.source',
  }
}

/** Their body doesn't count: what a decision was weighed against is not what it is about. */
function decisionsPart(system: string, values: Values): Part {
  const folder = `${system}/memory/decisions`
  return {
    indexes: [
      wordIn('notes_fts', ['title']),
      wordIn('notes_about', ['meta']),
      wordIn('notes_about', ['path'], folder),
    ],
    where: isAtAny('n.path', [folder], values),
    startsAtNewest: true,
    order: 'held DESC, path DESC',
    limit: MAX_DECISIONS,
    text: `substr(n.source, 1, length(${frontmatterOf('n.source')}) + ${DECISION_HEAD})`,
  }
}

function notesPart(system: string, words: readonly TopicWord[], values: Values): Part {
  const left = [system, getVaultLayout().templatesFolder]
  return {
    indexes: [
      wordIn('notes_fts', ['title', 'tags', 'text']),
      wordIn('notes_about', ['path', 'meta']),
    ],
    named: wordIn('notes_about', ['path']),
    where: `n.daily IS NULL AND n.${NOT_A_RUN_LOG} AND NOT ${isAtAny('n.path', left, values)}`,
    order: `held = ${words.length} DESC, isNamed DESC, changed DESC, path`,
    limit: BRIEF_NOTES + 1,
    text: `''`,
  }
}

/**
 * SQL over a match of the paths in `table`, for whether it goes on after the
 * name of `folder`, in which each path holds the words of that name. The index
 * marks its matches, and an unmarked rest would be as long as it is in the path.
 */
function isAfter(folder: string, table: WordIndex['table'], values: Values): string {
  const cases = spellingsOf(folder).map((spelled) => {
    const rest = `length(n.path) - ${[...spelled].length}`
    return `WHEN ${isAt('n.path', spelled, values)}
      THEN instr(substr(highlight(${table}, 0, char(1), ''), -(${rest})), char(1)) > 0`
  })
  return `CASE ${cases.join(' ')} ELSE TRUE END`
}

/** The closest notes for one part, by how many of the words each holds. */
function selectClosest(part: Part, words: readonly TopicWord[], values: Values): string {
  const near = part.indexes.map(({ table, queryOf }) => {
    const query = words.map((word) => `(${queryOf(word)})`).join(' OR ')
    return `SELECT id FROM (SELECT n.id
      FROM (SELECT rowid AS id FROM ${table} WHERE ${table} MATCH ${values.add(query)}
        ORDER BY rank LIMIT ${MAX_MATCHES}) hit
      CROSS JOIN notes n ON n.id = hit.id
      WHERE n.deleted = 0 AND ${part.where} LIMIT ${MAX_COUNTED})`
  })
  if (part.startsAtNewest) {
    near.push(`SELECT id FROM (SELECT n.id FROM notes n WHERE +n.deleted = 0 AND ${part.where}
      ORDER BY n.path DESC LIMIT ${MAX_NEWEST})`)
  }
  // `n.id` comes from the outer query, so each asks an index for one note.
  const isHeldBy = ({ table, queryOf, inFolder }: WordIndex, word: TopicWord): string => {
    const isElsewhere =
      inFolder !== undefined && isIn(inFolder, word) ? isAfter(inFolder, table, values) : 'TRUE'
    return `EXISTS (SELECT 1 FROM ${table}
      WHERE ${table} MATCH ${values.add(queryOf(word))} AND rowid = n.id AND ${isElsewhere})`
  }
  const held = words.map(
    (word) => `(${part.indexes.map((index) => isHeldBy(index, word)).join(' OR ')})`,
  )
  const { named } = part
  const isNamed = named === undefined ? ['FALSE'] : words.map((word) => isHeldBy(named, word))
  return `WITH counted AS MATERIALIZED (
      SELECT n.id, n.path, n.updated_at AS changed, ${held.join(' + ')} AS held,
        ${isNamed.join(' AND ')} AS isNamed
      FROM (${near.join('\nUNION ')}) near CROSS JOIN notes n ON n.id = near.id
    )
    SELECT n.path, substr(n.updated_at, 1, 10) AS day, close.held = ${words.length} AS isWhole,
      ${part.text} AS text
    FROM (SELECT * FROM counted WHERE held ${part.takesHalf ? '>=' : '>'} ${words.length} / 2.0
      ORDER BY ${part.order} LIMIT ${part.limit}) close
    CROSS JOIN notes n ON n.id = close.id`
}

/** Those of `closest` a Worker has the time to read. */
function factNotesOf(closest: readonly CloseNote[]): FactNotes {
  let chars = 0
  const read = closest.findIndex(({ text }, index) => {
    chars += text.length
    return index === MAX_FACT_NOTES || (index > 0 && chars > MAX_FACT_CHARS)
  })
  return { notes: read < 0 ? closest : closest.slice(0, read), hasMore: read >= 0 }
}

function briefNotesOf(closest: readonly CloseNote[]): BriefNote[] {
  const whole = closest.filter(({ isWhole }) => isWhole === 1)
  return (whole.length < ENOUGH ? closest : whole).map(({ path, day, isWhole }) => ({
    path,
    changed: day,
    partial: isWhole === 0,
  }))
}

/** What a memory holds on a topic (`NoteStore.topics`). */
export class TopicFinder {
  readonly #db: D1Database

  constructor(db: D1Database) {
    this.#db = db
  }

  /** The notes whose facts may be on the topic, the closest first. */
  async facts(words: readonly TopicWord[], system: string): Promise<FactNotes> {
    const [facts = []] = await this.#closest(words, [(values) => factsPart(system, values)])
    return factNotesOf(facts)
  }

  /** What a brief tells of its topic; each decision up to its title. */
  async related(
    words: readonly TopicWord[],
    system: string,
    episodesPath: string,
  ): Promise<RelatedNotes> {
    const [episodes = [], decisions = [], notes = [], facts = []] = await this.#closest(words, [
      (values) => episodesPart(episodesPath, values),
      (values) => decisionsPart(system, values),
      (values) => notesPart(system, words, values),
      (values) => factsPart(system, values),
    ])
    return { episodes, decisions, notes: briefNotesOf(notes), facts: factNotesOf(facts) }
  }

  /** The closest notes for each of `parts`. */
  async #closest(
    words: readonly TopicWord[],
    parts: readonly ((values: Values) => Part)[],
  ): Promise<CloseNote[][]> {
    if (words.length === 0) {
      return []
    }
    const found = await this.#db.batch<CloseNote>(
      parts.map((partOf) => {
        const values = new Values()
        return this.#db.prepare(selectClosest(partOf(values), words, values)).bind(...values.all)
      }),
    )
    return found.map(({ results }) => results)
  }
}

import type { Database } from '@kore/db'
import { sql, type Selectable } from 'kysely'
import { readNote } from '../graph/commands'
import {
  blockContextLinesAt,
  prepareBlockContextPaced,
  type BlockContextSource,
} from './block-context'
import { db } from './db'
import { extractSnippetTasks, type SnippetTask } from './snippet-tasks'
import type { BacklinkSort } from '../settings/schema-collections'
import { backlinkSortParts, type BacklinkSortField } from './backlink-sort'

export type Backlink = Pick<
  Selectable<Database['backlinks']>,
  'sourcePath' | 'targetRaw' | 'alias' | 'posFrom' | 'posTo'
>

/** Notes that link to `path` (resolved at query time via the `backlinks` view). */
export function getBacklinks(path: string): Promise<Backlink[]> {
  return db
    .selectFrom('backlinks')
    .where('targetPath', '=', path)
    .select(['sourcePath', 'targetRaw', 'alias', 'posFrom', 'posTo'])
    .orderBy('sourcePath')
    .execute()
}

/** One backlink with the context the panel renders (Plan 07). */
export interface BacklinkContext {
  sourcePath: string
  sourceTitle: string
  /**
   * Indexed links from this source to the target, before equal block contexts
   * collapse: the "mentions" the section shows and sorts by.
   */
  sourceMentionCount: number
  /**
   * The Markdown block context around the link (old Reflect's rules — see
   * {@link blockContextAt}): the whole paragraph, the containing list item with
   * its children, or the heading's section. Empty when the file is unreadable.
   * Never windowed: a half-cut Markdown token would garble the rendered snippet.
   */
  snippet: string
  posFrom: number
  /**
   * The snippet's rendered task checkboxes in document order, each anchored to
   * its source-note marker ({@link extractSnippetTasks}), so a checkbox click
   * in the panel can write the toggle through to the source note.
   */
  tasks: SnippetTask[]
}

/**
 * The last source note in a backlink page: its value of the page's sort key
 * (recency in ms, folded title, or mention count) with path as the
 * deterministic tiebreak. Only valid for the sort that produced it.
 */
export interface BacklinkSourceCursor {
  readonly key: number | string
  readonly sourcePath: string
}

/** Keyset page controls for {@link getBacklinksWithContext}. */
export interface BacklinkContextPageOptions {
  /** Maximum distinct source notes to return. A source is never split across pages. */
  readonly limit: number
  /** The previous page's final source, or `null` for the first page. */
  readonly cursor: BacklinkSourceCursor | null
  /** Source order; defaults to `date-desc`. The cursor must come from the same sort. */
  readonly sort?: BacklinkSort
}

/** One source-bounded page of incoming backlink contexts. */
export interface BacklinkContextPage {
  /** Deduplicated contexts for every source included in this page. */
  readonly contexts: BacklinkContext[]
  /** The next page's keyset cursor, or `null` when every source is loaded. */
  readonly nextCursor: BacklinkSourceCursor | null
  /**
   * Resolved wiki-link rows with an indexed source note, before block-context
   * deduplication. This is the only exact total available without reading
   * every source note, so it may be greater than the eventual number of
   * rendered contexts. Computed over every source whatever the cursor, but a
   * page with no source rows (only the first page of an unlinked note, or a
   * page racing a delete) reports 0.
   */
  readonly indexedLinkCount: number
}

/** How many parsed source notes {@link preparedSource} keeps. */
const PREPARED_SOURCE_LIMIT = 32

/** Parsed backlink sources by path, least recently used first. */
const preparedSources = new Map<string, { content: string; source: BlockContextSource }>()

/**
 * {@link prepareBlockContextPaced}, reusing the last parse of `path` while its
 * content is unchanged. Every autosave refetches the backlinks of every open
 * note, and each refetch reads all their sources again: without this, one
 * keystroke burst re-parsed every unchanged source note, a long one costing
 * hundreds of milliseconds on the main thread. Keyed by content, so an edit,
 * an external change or a graph switch can never serve a stale tree.
 */
async function preparedSource(path: string, content: string): Promise<BlockContextSource> {
  const cached = preparedSources.get(path)
  const source =
    cached !== undefined && cached.content === content
      ? cached.source
      : await prepareBlockContextPaced(content)
  preparedSources.delete(path)
  preparedSources.set(path, { content, source })
  const oldest = preparedSources.keys().next().value
  if (preparedSources.size > PREPARED_SOURCE_LIMIT && oldest !== undefined) {
    preparedSources.delete(oldest)
  }
  return source
}

const sourceRecency = sql<number>`coalesce(
  strftime('%s', "notes"."daily_date") * 1000,
  "notes"."updated_at"
)`

/** Each sort field's key column on the `sources` CTE. */
const SORT_COLUMNS: Record<BacklinkSortField, string> = {
  date: 'recency_ms',
  title: 'title_key',
  mentions: 'mention_count',
}

/** The `sources` column and direction `sort` orders by. */
function sortKey(sort: BacklinkSort): { column: string; descending: boolean } {
  const { field, direction } = backlinkSortParts(sort)
  return { column: SORT_COLUMNS[field], descending: direction === 'desc' }
}

/**
 * The keyset bound of `cursor` under `sort`: `after` keeps the sources that
 * order strictly after it (the next page), `through` the ones up to and
 * including it (the page's own range).
 */
function keysetBound(sort: BacklinkSort, cursor: BacklinkSourceCursor, side: 'after' | 'through') {
  const { column, descending } = sortKey(sort)
  const key = sql.raw(`"sources"."${column}"`)
  const beyond = sql.raw((side === 'after') === descending ? '<' : '>')
  const tie = sql.raw(side === 'after' ? '>' : '<=')
  return sql<boolean>`(
    ${key} ${beyond} ${cursor.key}
    or (${key} = ${cursor.key} and "sources"."source_path" ${tie} ${cursor.sourcePath})
  )`
}

/**
 * Backlinks of `path` with source titles and block-context snippets. One read
 * per distinct source; a source that vanished between query and read keeps its
 * row with an empty snippet (the index lags deletes only briefly). Mentions of
 * one source that produce an identical context collapse into one row — two
 * links to `path` in the same paragraph read as a single reference, exactly as
 * old Reflect deduplicated on `[target, contextHtml]`. Pages are bounded by
 * complete source notes rather than raw links: `limit` sources are selected by
 * recency/path keyset, then every matching position in those sources is
 * processed. Consequently `contexts.length` may be greater than `limit`.
 * `sort` orders the sources (see {@link BacklinkSort}); positions inside one
 * source always stay in document order.
 */
export async function getBacklinksWithContext(
  path: string,
  options: BacklinkContextPageOptions,
): Promise<BacklinkContextPage> {
  if (!Number.isSafeInteger(options.limit) || options.limit <= 0) {
    throw new RangeError('backlink page limit must be a positive safe integer')
  }

  const sort = options.sort ?? 'date-desc'
  const { column, descending } = sortKey(sort)
  // One row per source note: its sort keys, its mention count and (as a window
  // over the whole group, before any keyset filter) the total link count.
  const withSources = db.with('sources', (query) =>
    query
      .selectFrom('backlinks')
      .innerJoin('notes', 'notes.path', 'backlinks.sourcePath')
      .where('targetPath', '=', path)
      .groupBy('backlinks.sourcePath')
      .select([
        'backlinks.sourcePath as sourcePath',
        'notes.title as sourceTitle',
        'notes.titleKey as titleKey',
        sourceRecency.as('recencyMs'),
        sql<number>`count(*)`.as('mentionCount'),
        sql<number>`sum(count(*)) over ()`.as('indexedLinkCount'),
      ])
      .$narrowType<{ sourcePath: string }>(),
  )
  const orderedKey = sql.raw(`"sources"."${column}" ${descending ? 'desc' : 'asc'}`)

  let sourceQuery = withSources
    .selectFrom('sources')
    .select([
      'sources.sourcePath',
      'sources.sourceTitle',
      'sources.mentionCount',
      'sources.indexedLinkCount',
      sql<number | string>`${sql.raw(`"sources"."${column}"`)}`.as('sortKey'),
    ])
  if (options.cursor !== null) {
    sourceQuery = sourceQuery.where(keysetBound(sort, options.cursor, 'after'))
  }

  const candidateLimit =
    options.limit === Number.MAX_SAFE_INTEGER ? options.limit : options.limit + 1
  const candidateSources = await sourceQuery
    .orderBy(orderedKey)
    .orderBy('sources.sourcePath')
    .limit(candidateLimit)
    .execute()
  const pageSources = candidateSources.slice(0, options.limit)
  const lastSource = pageSources.at(-1)
  const nextCursor =
    candidateSources.length > options.limit && lastSource !== undefined
      ? { key: lastSource.sortKey, sourcePath: lastSource.sourcePath }
      : null
  const indexedLinkCount = candidateSources[0]?.indexedLinkCount ?? 0

  if (lastSource === undefined) {
    return { contexts: [], nextCursor: null, indexedLinkCount }
  }

  // Select the complete source range rather than binding one parameter per
  // source path. This keeps arbitrarily large safe limits below SQLite's bound
  // parameter ceiling; the selected-path guard below also closes the tiny race
  // where an index write lands between the source and context queries.
  let contextRowQuery = withSources
    .selectFrom('backlinks')
    .innerJoin('sources', 'sources.sourcePath', 'backlinks.sourcePath')
    .where('backlinks.targetPath', '=', path)
    .where(
      keysetBound(sort, { key: lastSource.sortKey, sourcePath: lastSource.sourcePath }, 'through'),
    )
    .select(['backlinks.sourcePath', 'backlinks.posFrom'])
    .$narrowType<{ sourcePath: string; posFrom: number }>()
  if (options.cursor !== null) {
    contextRowQuery = contextRowQuery.where(keysetBound(sort, options.cursor, 'after'))
  }
  const rows = await contextRowQuery.orderBy('backlinks.posFrom').execute()

  const selectedSourcePaths = new Set(pageSources.map((source) => source.sourcePath))
  const positionsBySource = new Map<string, number[]>()
  for (const row of rows) {
    if (!selectedSourcePaths.has(row.sourcePath)) {
      continue
    }
    const positions = positionsBySource.get(row.sourcePath)
    if (positions === undefined) {
      positionsBySource.set(row.sourcePath, [row.posFrom])
    } else {
      positions.push(row.posFrom)
    }
  }

  // Every spelling that resolves to the target (title, aliases, daily date),
  // so sibling branches co-group under any of them — old Reflect compared
  // resolved note ids, not link text.
  const targetKeys = new Set(
    (await db.selectFrom('noteKeys').where('notePath', '=', path).select('key').execute())
      .map((row) => row.key)
      .filter((key): key is string => typeof key === 'string'),
  )

  // One read *and at most one parse* per distinct source: a well-linked
  // source contributes many rows, and context extraction walks the parsed body.
  const sources = new Map<string, BlockContextSource | null>()
  await Promise.all(
    pageSources.map(async ({ sourcePath }) => {
      try {
        sources.set(sourcePath, await preparedSource(sourcePath, await readNote(sourcePath)))
      } catch {
        sources.set(sourcePath, null)
      }
    }),
  )

  const results: BacklinkContext[] = []
  for (const pageSource of pageSources) {
    const source = sources.get(pageSource.sourcePath)
    const seenSnippets = new Set<string>()
    for (const posFrom of positionsBySource.get(pageSource.sourcePath) ?? []) {
      const context =
        source == null
          ? { text: '', lineOrigins: [], lineSourceTexts: [] }
          : blockContextLinesAt(source, posFrom, targetKeys)
      const snippet = context.text
      if (snippet !== '') {
        if (seenSnippets.has(snippet)) {
          continue
        }
        seenSnippets.add(snippet)
      }
      results.push({
        sourcePath: pageSource.sourcePath,
        sourceTitle: pageSource.sourceTitle,
        sourceMentionCount: pageSource.mentionCount,
        snippet,
        posFrom,
        tasks: extractSnippetTasks(snippet, context.lineOrigins, context.lineSourceTexts),
      })
    }
  }
  return { contexts: results, nextCursor, indexedLinkCount }
}

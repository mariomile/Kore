import { sql } from 'kysely'
import { db } from './db'
import type { IndexedTag } from './indexed-note'
import type { ListNoteTagsOptions, NoteTagFacet } from './note-list'
import { inClauseChunks } from './query-utils'

/**
 * Nested tags (`#domain/ai`, `#type/person`) as a tree — the sidebar's Types
 * section. Obsidian's semantics: a tag is the parent of every tag that
 * extends it by a `/` segment, and a parent stands for its whole subtree, so
 * its count and its page cover notes carrying any descendant. A parent need
 * not be used on its own to appear; one that is still opens the same page.
 */

/** One prefix of the tag hierarchy with its distinct non-daily note count. */
export interface TagTreeCount {
  /** Folded tag path, e.g. `domain/ai`. */
  readonly key: string
  /** Display casing of the same path, e.g. `Domain/ai`. */
  readonly tag: string
  /** Non-daily notes carrying this tag or any tag below it. */
  readonly count: number
  /** True when at least one note carries this exact tag (not only a descendant). */
  readonly direct?: boolean
}

/** One node of the tag tree. */
export interface TagTreeNode {
  /** Folded tag path — the key icons and the tag filter compare on. */
  readonly key: string
  /** Full display tag (`Domain/ai`) — what a row navigates to. */
  readonly tag: string
  /** The last segment in display casing (`ai`). */
  readonly name: string
  /** Non-daily notes carrying this tag or any descendant, each counted once. */
  readonly count: number
  /** True when at least one note carries this exact tag (not only a descendant). */
  readonly direct?: boolean
  /** Child tags, ordered by key like the flat facet list. */
  readonly children: readonly TagTreeNode[]
}

interface MutableNode {
  key: string
  tag: string
  name: string
  count: number
  direct?: boolean
  children: MutableNode[]
}

function lastSegment(path: string): string {
  return path.slice(path.lastIndexOf('/') + 1)
}

function freeze(node: MutableNode): TagTreeNode {
  return { ...node, children: node.children.map(freeze) }
}

/**
 * Group per-prefix counts into a tree. Rows may arrive in any order; a row
 * whose parent prefix is missing hangs from its nearest present ancestor (or
 * the root), and a row with an empty last segment (`#a/`) is dropped — its
 * notes are already counted by its parent.
 */
export function buildTagTree(rows: readonly TagTreeCount[]): TagTreeNode[] {
  const sorted = [...rows].sort((left, right) =>
    left.key < right.key ? -1 : left.key > right.key ? 1 : 0,
  )
  const byKey = new Map<string, MutableNode>()
  const roots: MutableNode[] = []
  for (const row of sorted) {
    const name = lastSegment(row.tag)
    if (name === '' || byKey.has(row.key)) {
      continue
    }
    const node: MutableNode = {
      key: row.key,
      tag: row.tag,
      name,
      count: row.count,
      ...(row.direct !== undefined ? { direct: row.direct } : {}),
      children: [],
    }
    byKey.set(row.key, node)
    let parent: MutableNode | undefined
    for (
      let slash = row.key.lastIndexOf('/');
      slash > 0;
      slash = row.key.lastIndexOf('/', slash - 1)
    ) {
      parent = byKey.get(row.key.slice(0, slash))
      if (parent !== undefined) {
        break
      }
    }
    if (parent === undefined) {
      roots.push(node)
    } else {
      parent.children.push(node)
    }
  }
  return roots.map(freeze)
}

/** One row of the sidebar's Types shelf: a tag with a definition note, flat. */
export type TypeShelfEntry = TagTreeNode

/**
 * Splits the tag tree into configured tags (those with a definition in
 * `typeKeys`) and remaining unconfigured tags in one pass (TDR 0005
 * Amendment I):
 * - Every configured tag is hoisted into `types`, sorted by display name,
 *   with no children: a type has no subtypes (Mario, 2026-12-08). Its
 *   unconfigured sub-tags (`#book/sci-fi` under the `#book` type) move to
 *   `tags` as top-level rows named by their full path (`book/sci-fi`), so
 *   each still appears exactly once. A configured tag no note carries yet
 *   still gets a row with count 0.
 * - Pure structural wrapper prefixes (`direct !== true`) whose children were
 *   all hoisted drop cleanly at every depth, while any unconfigured parent
 *   that notes directly carry (`direct === true`) stays reachable in `tags`.
 */
export function splitTypesFromTags(
  tree: readonly TagTreeNode[],
  typeKeys: readonly string[],
): { types: TagTreeNode[]; tags: TagTreeNode[] } {
  const wanted = new Set(typeKeys)
  const found = new Map<string, TagTreeNode>()
  // A type's sub-tags, lifted into the tag list under their full path.
  const lifted: TagTreeNode[] = []
  const prune = (nodes: readonly TagTreeNode[]): TagTreeNode[] => {
    const kept: TagTreeNode[] = []
    for (const node of nodes) {
      const children = prune(node.children)
      if (wanted.has(node.key)) {
        found.set(node.key, { ...node, children: [] })
        lifted.push(...children.map((child) => ({ ...child, name: child.tag })))
        continue
      }
      const emptiedWrapper =
        node.direct !== true && node.children.length > 0 && children.length === 0
      if (!emptiedWrapper) {
        kept.push({ ...node, children })
      }
    }
    return kept
  }
  const tags = [...prune(tree), ...lifted].sort((left, right) => left.key.localeCompare(right.key))
  const types = [...wanted]
    .map((key): TagTreeNode => {
      const node = found.get(key)
      return (
        node ?? {
          key,
          tag: key,
          name: key.slice(key.lastIndexOf('/') + 1),
          count: 0,
          children: [],
        }
      )
    })
    .sort((left, right) => left.name.localeCompare(right.name, undefined, { sensitivity: 'base' }))
  return { types, tags }
}

interface TagPrefixRow extends TagTreeCount {
  /** 1 when some note carries this exact tag, 0 for a pure parent prefix. */
  readonly used: number
}

/**
 * Every tag prefix carried by a non-daily note, with its distinct note count.
 * A recursive CTE walks each tag's `/` segments on the folded key and the
 * display tag in step (folding never adds or removes a `/`), so `domain`
 * appears once with every note under `domain/…` counted once, even a note
 * tagged both `#domain/ai` and `#domain/design`. `used` marks the prefixes
 * that are whole tags (their segments are exhausted on some note).
 */
async function listTagPrefixes(options: ListNoteTagsOptions): Promise<TagPrefixRow[]> {
  const privacy = options.excludePrivate === true ? sql`AND notes.is_private = 0` : sql``
  const result = await sql<TagPrefixRow>`
    WITH RECURSIVE parts(note_path, key_prefix, tag_prefix, key_rest, tag_rest) AS (
      SELECT tags.note_path, '', '', tags.tag_key || '/', tags.tag || '/'
      FROM tags JOIN notes ON notes.path = tags.note_path
      WHERE notes.kind = 'note' AND tags.member = 1 ${privacy}
      UNION
      SELECT
        note_path,
        key_prefix || CASE WHEN key_prefix = '' THEN '' ELSE '/' END
          || substr(key_rest, 1, instr(key_rest, '/') - 1),
        tag_prefix || CASE WHEN tag_prefix = '' THEN '' ELSE '/' END
          || substr(tag_rest, 1, instr(tag_rest, '/') - 1),
        substr(key_rest, instr(key_rest, '/') + 1),
        substr(tag_rest, instr(tag_rest, '/') + 1)
      FROM parts
      WHERE key_rest <> '' AND instr(tag_rest, '/') > 0
    )
    SELECT
      key_prefix AS key,
      min(tag_prefix) AS tag,
      count(DISTINCT note_path) AS count,
      max(key_rest = '') AS used
    FROM parts
    WHERE key_prefix <> ''
    GROUP BY key_prefix
    ORDER BY key_prefix
  `.execute(db)
  return result.rows
}

/** Every tag prefix on a non-daily note with its subtree note count. */
export async function listTagTreeCounts(
  options: ListNoteTagsOptions = {},
): Promise<TagTreeCount[]> {
  return (await listTagPrefixes(options)).map(({ key, tag, count, used }) => ({
    key,
    tag,
    count,
    direct: used !== 0,
  }))
}

/**
 * Every tag used on a non-daily note, alphabetical by folded key, counting the
 * notes the tag's page lists: those carrying it or any tag nested under it.
 */
export async function listUsedTagCounts(
  options: ListNoteTagsOptions = {},
): Promise<NoteTagFacet[]> {
  return (await listTagPrefixes(options))
    .filter((row) => row.used !== 0)
    .map(({ tag, count }) => ({ tag, count }))
}

/**
 * What one note contributes to {@link listTagPrefixes}: its member tags (key
 * and display casing) and whether it is private. Two note states with the
 * same signature give the tag tree the same rows, so a save that keeps it
 * (an edit to the body, the common case) needn't refetch the tree. A note
 * with no member tags contributes nothing, whatever its privacy: ''.
 */
export function tagTreeSignature(
  isPrivate: boolean,
  tags: readonly Pick<IndexedTag, 'tag' | 'tagKey' | 'member'>[],
): string {
  const members = tags
    .filter((tag) => tag.member)
    .map((tag) => `${tag.tagKey}\u{0}${tag.tag}`)
    .sort()
  return members.length === 0 ? '' : `${isPrivate ? 1 : 0}\u{1}${members.join('\u{1}')}`
}

/** The stored {@link tagTreeSignature} of each note in `paths`; absent means ''. */
export async function getTagTreeSignaturesByPath(
  paths: readonly string[],
): Promise<Map<string, string>> {
  const rows: { notePath: string; tag: string; tagKey: string; isPrivate: number }[] = []
  for (const chunk of inClauseChunks([...paths])) {
    rows.push(
      ...(await db
        .selectFrom('tags')
        .innerJoin('notes', 'notes.path', 'tags.notePath')
        .where('tags.notePath', 'in', chunk)
        .where('tags.member', '=', 1)
        .select(['tags.notePath', 'tags.tag', 'tags.tagKey', 'notes.isPrivate'])
        .execute()),
    )
  }
  const byPath = new Map<string, { isPrivate: boolean; tags: IndexedTag[] }>()
  for (const row of rows) {
    const entry = byPath.get(row.notePath) ?? { isPrivate: row.isPrivate !== 0, tags: [] }
    entry.tags.push({ tag: row.tag, tagKey: row.tagKey, member: true })
    byPath.set(row.notePath, entry)
  }
  return new Map(
    [...byPath].map(([path, entry]) => [path, tagTreeSignature(entry.isPrivate, entry.tags)]),
  )
}

/** The Types section's tree: every tag on a non-daily note, nested on `/`. */
export async function getTagTree(): Promise<TagTreeNode[]> {
  return buildTagTree(await listTagTreeCounts())
}

const nameCollator = new Intl.Collator(undefined, { sensitivity: 'base' })

/**
 * The sidebar's tag filter: the rows whose name contains `query` (case- and
 * accent-blind), with the parents that lead to them, and the parent keys to
 * open so every match shows. An empty query keeps the tree; null means no
 * tag matches. The folder shelf's twin (`filterFolderTree`).
 */
export function filterTagTree(
  nodes: readonly TagTreeNode[],
  query: string,
): { nodes: readonly TagTreeNode[]; expand: readonly string[] } | null {
  const needle = query.trim()
  if (needle === '') {
    return { nodes, expand: [] }
  }
  const matches = (name: string): boolean => {
    for (let start = 0; start <= name.length - needle.length; start += 1) {
      if (nameCollator.compare(name.slice(start, start + needle.length), needle) === 0) {
        return true
      }
    }
    return false
  }
  const expand: string[] = []
  const prune = (node: TagTreeNode): TagTreeNode | null => {
    if (matches(node.name)) {
      return node
    }
    const children = node.children.map(prune).filter((child) => child !== null)
    if (children.length === 0) {
      return null
    }
    expand.push(node.key)
    return { ...node, children }
  }
  const kept = nodes.map(prune).filter((node) => node !== null)
  return kept.length === 0 ? null : { nodes: kept, expand }
}

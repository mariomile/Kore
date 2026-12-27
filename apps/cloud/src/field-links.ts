import { isTemplatePath } from '@kore/core/graph/paths'
import { frontmatterTagNames, membershipLineTags } from '@kore/core/markdown/extract'
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import type { FieldLink, ReachedNote } from '@kore/core/tags/field-values'
import {
  isOfType,
  requiredTarget,
  type TypeDefinitions,
  typeKey,
  typeOfOldTag,
} from '@kore/core/tags/type-contract'
import type { LinkedNote } from './linked-notes'
import { claimants, linkTarget, MAX_TARGETS } from './note-names'
import type { NoteStore } from './store'

/** The notes a link field leads to, or may lead to, and what types they are. */

/** A note, with the tags that say what it is: a `#tag` its text only mentions is not among them. */
export interface TypedNote extends ReachedNote {
  readonly note: LinkedNote
}

/**
 * The tags each of `notes` is a member of. The frontmatter tells, but for a
 * type (or one of `targets`, the tags links ask for) that only the text names,
 * on a line of tags or in passing: the few notes with one are read whole.
 */
export async function withMembership(
  store: NoteStore,
  types: TypeDefinitions,
  notes: readonly LinkedNote[],
  targets: readonly string[] = [],
): Promise<TypedNote[]> {
  const read = notes.map((note) => {
    const tags = frontmatterTagNames(parseFrontmatter(note.frontmatter).data)
    const declared = new Set(tags.map(typeKey))
    const isUnsure = note.tags
      .split(' ')
      .some(
        (tag) =>
          !declared.has(typeKey(tag)) &&
          (types.has(typeKey(tag)) ||
            typeOfOldTag(types, tag) !== undefined ||
            targets.some((target) => isOfType(types, tag, target))),
      )
    return { note, path: note.path, tags, isUnsure }
  })
  const unsure = read.filter(({ isUnsure }) => isUnsure).map(({ path }) => path)
  const sources = await store.links.sources(unsure)
  return read.map(({ note, path, tags }) => {
    const source = sources.get(path)
    const inText = source === undefined ? [] : membershipLineTags(splitFrontmatter(source).body)
    return { note, path, tags: [...tags, ...inText] }
  })
}

/** The notes each of `links` may mean. */
export async function reachedNotes(
  store: NoteStore,
  types: TypeDefinitions,
  links: readonly FieldLink[],
): Promise<(link: FieldLink) => readonly TypedNote[]> {
  const targets = [...new Set(links.map(({ target }) => target))]
  const reached = new Map<string, readonly LinkedNote[]>()
  for (let index = 0; index < targets.length; index += MAX_TARGETS) {
    const part = targets
      .slice(index, index + MAX_TARGETS)
      .flatMap((name) => ({ name, target: linkTarget(name) ?? { path: null, key: null } }))
    const claimed = await claimants(
      store,
      part.map(({ target }) => target),
    )
    for (const { name, target } of part) {
      reached.set(name, claimed(target))
    }
  }
  const notes = new Map(
    [...reached.values()]
      .flat()
      .filter(({ path }) => !isTemplatePath(path))
      .map((note) => [note.path, note]),
  )
  const wanted = links.flatMap(({ property }) => requiredTarget(types, property) ?? [])
  const typed = new Map(
    (await withMembership(store, types, [...notes.values()], [...new Set(wanted)])).map((note) => [
      note.path,
      note,
    ]),
  )
  return ({ target }) => (reached.get(target) ?? []).flatMap(({ path }) => typed.get(path) ?? [])
}

/**
 * Notes of the type `target` (null: of any) that `query` may mean: those it
 * names (title, alias or file name), then those that hold any of its words,
 * best title match first.
 */
export async function candidatesFor(
  store: NoteStore,
  types: TypeDefinitions,
  target: string | null,
  query: string,
  limit: number,
): Promise<LinkedNote[]> {
  const accepted =
    target === null
      ? null
      : [...new Set([typeKey(target), ...types.keys()])].filter((key) =>
          isOfType(types, key, target),
        )
  const meant = linkTarget(query)
  // The index matches a tag's words, so a few more are read than are asked for.
  const [named, worded] = await Promise.all([
    claimants(store, meant === null ? [] : [meant]),
    store.tags.notesWith(accepted, query, limit * 3),
  ])
  const found = new Map(
    [...(meant === null ? [] : named(meant)), ...worded]
      .filter(({ path }) => !isTemplatePath(path))
      .map((note) => [note.path, note]),
  )
  const wanted = target === null ? [] : [target]
  return (await withMembership(store, types, [...found.values()], wanted))
    .filter(({ tags }) => target === null || tags.some((tag) => isOfType(types, tag, target)))
    .map(({ note }) => note)
    .slice(0, limit)
}

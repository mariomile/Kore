import { membershipLineTags } from '@kore/core/markdown/extract'
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import { memberTagsOf } from '@kore/core/markdown/note-tag'
import {
  type FieldIssue,
  type FieldLink,
  linkIssue,
  linksIn,
  newValues,
  type NoteTyping,
  pathLink,
  tagItems,
  typingOf,
  undeclaredKeys,
  valueIssues,
} from '@kore/core/tags/field-values'
import { nextNumberKeys, startingValues } from '@kore/core/tags/starting-values'
import {
  fieldsOf,
  isOfType,
  leadingTypes,
  requiredTarget,
  type TypeDefinition,
  type TypeDefinitions,
  typesAmong,
} from '@kore/core/tags/type-contract'
import { candidatesFor, reachedNotes } from './field-links'
import type { NoteStore, WritePrecondition } from './store'
import { ToolError } from './tool-error'

/** Holds what an agent writes in a note's tags and properties against the vault's types. */

/** Links in properties one call may set. */
const MAX_LINKS = 100

/** Notes proposed in place of a link that leads to one of the wrong type. */
const MAX_NEAR = 5

/** Something to know about a write that is no reason to refuse it. */
export interface FieldWarning {
  readonly field: string
  readonly problem: string
}

/** What a write is worth knowing for, once nothing in it is refused. */
export interface CheckedValues {
  readonly warnings: readonly FieldWarning[]
  /** The definitions it was held against, for the write to go in only if they still stand. */
  readonly basedOn: readonly WritePrecondition[]
}

/** The issue of a link to the wrong note, with those of the right type its name may have meant. */
async function withNear(
  store: NoteStore,
  types: TypeDefinitions,
  { property, target }: FieldLink,
  issue: FieldIssue,
): Promise<FieldIssue> {
  const type = requiredTarget(types, property)
  if (issue.alternatives !== undefined || type === null) {
    return issue
  }
  const near = await candidatesFor(store, types, type, target, MAX_NEAR)
  return near.length === 0
    ? issue
    : { ...issue, alternatives: near.map(({ path }) => pathLink(path)) }
}

function warningsOf(
  types: TypeDefinitions,
  noteTypes: readonly TypeDefinition[],
  undeclared: readonly string[],
  missing: readonly FieldLink[],
): FieldWarning[] {
  const names = leadingTypes(types, noteTypes).map(({ name }) => name)
  const unanswered = new Map<string, string[]>()
  for (const { property, value } of missing) {
    unanswered.set(property.key, [...(unanswered.get(property.key) ?? []), value])
  }
  return [
    ...(names.length === 0 ? [] : undeclared).map((field) => ({
      field,
      problem: `not a field of ${names.join(' or ')}: kept as written`,
    })),
    ...[...unanswered].map(([field, links]) => ({
      field,
      problem: `no note here answers to ${links.join(', ')}: empty until one does, or private`,
    })),
  ]
}

/** The definitions that say what notes of `noteTypes` hold and their `links` may lead to. */
function definitionsBehind(
  types: TypeDefinitions,
  noteTypes: readonly TypeDefinition[],
  reachedTags: readonly string[],
): WritePrecondition[] {
  const tags = [...noteTypes.map(({ key }) => key), ...reachedTags]
  return [...types.values()]
    .filter(({ key }) => tags.some((tag) => isOfType(types, tag, key)))
    .map(({ path, version }) => ({ path, version }))
}

/**
 * Hold a note's typing and `properties` against its types, and refuse what
 * doesn't fit, all of it at once. Only worth a warning: a property no type
 * declares, which is the user's to keep, and a link to a note that isn't
 * here, which may be private or not written yet.
 */
export async function checkedValues(
  store: NoteStore,
  types: TypeDefinitions,
  typing: Pick<NoteTyping, 'types' | 'issues'>,
  properties: Readonly<Record<string, unknown>>,
): Promise<CheckedValues> {
  const fields = fieldsOf(typing.types)
  const links = linksIn(fields, properties)
  if (links.length > MAX_LINKS) {
    throw new ToolError(`A call may set at most ${MAX_LINKS} links in properties.`, 'LIMIT')
  }
  const reached = await reachedNotes(store, types, links)
  const wrong = await Promise.all(
    links.map(async (link) => {
      const issue = linkIssue(types, link, reached(link))
      return issue === null ? [] : [await withNear(store, types, link, issue)]
    }),
  )
  const issues = [...typing.issues, ...valueIssues(fields, properties), ...wrong.flat()]
  if (issues.length > 0) {
    throw new ToolError('Nothing was written: mend each of `issues`.', 'VALIDATION', { issues })
  }
  const linkedTags = links.flatMap((link) => reached(link).flatMap(({ tags }) => tags))
  return {
    warnings: warningsOf(
      types,
      typing.types,
      undeclaredKeys(fields, properties),
      links.filter((link) => reached(link).length === 0),
    ),
    basedOn: definitionsBehind(types, typing.types, linkedTags),
  }
}

/** What a note starts with when it becomes one of some types, as the apps fill it in. */
export interface Starting {
  readonly values: Readonly<Record<string, unknown>>
  readonly warnings: readonly FieldWarning[]
}

/** The {@link Starting} values of `noteTypes` for the fields that `isOpen`. */
export function startingFields(
  store: NoteStore,
  types: TypeDefinitions,
  noteTypes: readonly TypeDefinition[],
  isOpen: (key: string) => boolean,
): Starting {
  const type = {
    properties: [...fieldsOf(noteTypes).values()].filter(({ key }) => isOpen(key)),
  }
  const names = leadingTypes(types, noteTypes).map(({ name }) => name)
  return {
    values: startingValues(type, { at: new Date(store.now()) }),
    warnings: [
      ...(names.length < 2
        ? []
        : [{ field: 'tags', problem: `the note is of several types: ${names.join(', ')}` }]),
      ...nextNumberKeys(type).map((field) => ({
        field,
        problem: 'left empty: the app numbers this field',
      })),
    ],
  }
}

/** New values for a note's properties, held against its types. */
export interface CheckedPatch extends CheckedValues {
  readonly set: Readonly<Record<string, unknown>>
}

/**
 * `set` as it may go into a note with this `source`: its tags in the vault's
 * spelling, its values held against the types the note then has. What the
 * note already holds is not judged. A type it didn't have brings its starting
 * values, but for the keys in `unset`.
 */
export async function checkPatch(
  store: NoteStore,
  source: string,
  set: Readonly<Record<string, unknown>>,
  unset: readonly string[],
): Promise<CheckedPatch> {
  const types = await store.tags.types()
  const { raw, body } = splitFrontmatter(source)
  const { data } = parseFrontmatter(raw)
  const { tags: newTags, ...given } = set
  const values = newValues(given, data)
  const current = typesAmong(types, memberTagsOf(source))
  if (types.size === 0 || newTags === undefined || newTags === null) {
    const typing = { types: current, issues: [] }
    return { set, ...(await checkedValues(store, types, typing, values)) }
  }
  const typing = typingOf(types, tagItems(newTags), tagItems(data['tags']).map(String))
  // A line of tags in the text is not the caller's to change here, so its types stay.
  const noteTypes = [...new Set([...typing.types, ...typesAmong(types, membershipLineTags(body))])]
  const isJoined = noteTypes.some((type) => !current.includes(type))
  const had = fieldsOf(current)
  const starting = startingFields(
    store,
    types,
    isJoined ? noteTypes : [],
    (key) =>
      !had.has(key) && given[key] === undefined && data[key] === undefined && !unset.includes(key),
  )
  const checked = await checkedValues(store, types, { ...typing, types: noteTypes }, values)
  return {
    ...checked,
    set: { ...set, tags: typing.tags, ...starting.values },
    warnings: [...starting.warnings, ...checked.warnings],
  }
}

import { membershipLineTags } from '../markdown/extract'
import { splitFrontmatter, parseFrontmatter } from '../markdown/frontmatter'
import { foldKey, foldTag } from '../markdown/keys'
import { openingHeading, stripLeadingHeading } from '../markdown/note-title'
import { resolveTagTypes, tagAncestors } from './tag-inheritance'
import {
  PERSON_DEFAULT_TARGET,
  parseTagTypeFrontmatter,
  tagNameForDefinitionPath,
  type TagProperty,
  type TagType,
} from './tag-type'

/**
 * The vault's types as an agent needs them to write a note right the first
 * time: which ones exist, and what their notes hold. Read from the same
 * `tags/` definitions the apps use, so there is no second list to keep in
 * step.
 */

/** One type: its definition note, read. */
export interface TypeDefinition {
  /** The tag, folded: the type's stable name. */
  readonly key: string
  /** The name to show and write; the key itself where nothing says more. */
  readonly name: string
  /** The definition note. */
  readonly path: string
  /** The revision `path` was read at. */
  readonly version: number
  /** What the definition note says about the type, on one line; null when it says nothing. */
  readonly description: string | null
  /** Other names the definition answers to (`aliases:`). */
  readonly aliases: readonly string[]
  readonly type: TagType
}

/** The vault's types by key, each with the fields of the types it builds on. */
export type TypeDefinitions = ReadonlyMap<string, TypeDefinition>

/** Longest description handed to an agent. */
const MAX_DESCRIPTION = 300

/** What a tag or type was called, without `#` or spaces around it. */
export function bareTag(name: string): string {
  return name.normalize('NFC').trim().replace(/^#/, '')
}

/** The key of the type called `name`. */
export function typeKey(name: string): string {
  return foldTag(bareTag(name))
}

/** The type the note at `path` defines, with its own fields alone; null when it defines none. */
export function readTypeDefinition(note: {
  readonly path: string
  readonly version: number
  readonly source: string
}): TypeDefinition | null {
  const { path, version, source } = note
  const tag = tagNameForDefinitionPath(path.normalize('NFC'))
  const { raw, body } = splitFrontmatter(source)
  const frontmatter = parseFrontmatter(raw).data
  const type = parseTagTypeFrontmatter(frontmatter)
  if (tag === null || type === null) {
    return null
  }
  const key = typeKey(tag)
  const spellings = [openingHeading(body) ?? '', tag].map(bareTag)
  const description = stripLeadingHeading(body).replaceAll(/\s+/g, ' ').trim()
  return {
    key,
    name: spellings.find((name) => name !== key && foldTag(name) === key) ?? key,
    path,
    version,
    description: description === '' ? null : description.slice(0, MAX_DESCRIPTION),
    aliases: frontmatter.aliases,
    type,
  }
}

/** `definitions` as the vault's types, in the order of their keys. */
export function typeDefinitions(definitions: readonly TypeDefinition[]): TypeDefinitions {
  const resolved = resolveTagTypes(new Map(definitions.map(({ key, type }) => [key, type])))
  return new Map(
    definitions
      .toSorted((left, right) => (left.key < right.key ? -1 : 1))
      .map((definition) => [
        definition.key,
        { ...definition, type: resolved.get(definition.key) ?? definition.type },
      ]),
  )
}

/**
 * The type `name` means: its tag in any casing, or a name that only its
 * definition lists under `aliases`.
 */
export function typeNamed(types: TypeDefinitions, name: string): TypeDefinition | undefined {
  const key = typeKey(name)
  const [alias, another] = [...types.values()].filter(({ aliases }) =>
    aliases.some((other) => typeKey(other) === key),
  )
  return types.get(key) ?? (another === undefined ? alias : undefined)
}

/**
 * The type that `tag` is an old name of: a `type/…` tag the vault has no
 * definition for, whose last part names a type it does have.
 */
export function typeOfOldTag(types: TypeDefinitions, tag: string): TypeDefinition | undefined {
  const key = typeKey(tag)
  return key.startsWith('type/') && !types.has(key)
    ? typeNamed(types, key.split('/').at(-1) ?? '')
    : undefined
}

/** The types among `tags`, each once. */
export function typesAmong(types: TypeDefinitions, tags: readonly string[]): TypeDefinition[] {
  return [...new Set(tags.flatMap((tag) => types.get(typeKey(tag)) ?? []))]
}

/** Whether a note tagged `tag` is of the type `target`: itself, by an old name, or a type that builds on it. */
export function isOfType(types: TypeDefinitions, tag: string, target: string): boolean {
  const seen = new Set<string>()
  const queue = [typeOfOldTag(types, tag)?.key ?? typeKey(tag)]
  for (let key = queue.pop(); key !== undefined; key = queue.pop()) {
    if (key === typeKey(target)) {
      return true
    }
    if (!seen.has(key)) {
      seen.add(key)
      queue.push(...tagAncestors(key), ...(types.get(key)?.type.extends ?? []))
    }
  }
  return false
}

/**
 * What the tag of a note of the type `target` holds, folded: one of these, or
 * its last part when it is an old name (`type/work/job` for `job`).
 */
export function tagsOfType(types: TypeDefinitions, target: string): string[] {
  const keys = [...new Set([typeKey(target), ...types.keys()])].filter((key) =>
    isOfType(types, key, target),
  )
  const oldNames = keys.flatMap((key) => types.get(key)?.aliases ?? [])
  return [...new Set([...keys, ...oldNames.map(typeKey)])]
}

/** Those of `noteTypes` that none of the others builds on: more than one, and the note is two things. */
export function leadingTypes(
  types: TypeDefinitions,
  noteTypes: readonly TypeDefinition[],
): TypeDefinition[] {
  return noteTypes.filter(
    ({ key }) => !noteTypes.some((other) => other.key !== key && isOfType(types, other.key, key)),
  )
}

/** The fields of several types together: the first to declare a key has it, as in the apps. */
export function fieldsOf(types: readonly TypeDefinition[]): ReadonlyMap<string, TagProperty> {
  const fields = new Map<string, TagProperty>()
  for (const property of types.flatMap(({ type }) => type.properties)) {
    if (!fields.has(property.key)) {
      fields.set(property.key, property)
    }
  }
  return fields
}

/** Whether a field holds links to other notes. */
export function isLinkField({ type }: TagProperty): boolean {
  return type === 'relation' || type === 'relations' || type === 'person'
}

/**
 * The type a link field's notes must have, by its name here, or null for any
 * note. A `person` field asks for the vault's own `person` type only where it
 * has one.
 */
export function requiredTarget(types: TypeDefinitions, property: TagProperty): string | null {
  if (!isLinkField(property)) {
    return null
  }
  const fallback =
    property.type === 'person' && types.has(PERSON_DEFAULT_TARGET) ? PERSON_DEFAULT_TARGET : null
  const target = property.target ?? fallback
  return target === null ? null : (types.get(typeKey(target))?.name ?? target)
}

/**
 * What an agent must hear before `body` becomes the text of a new note called
 * `title`: Kore writes the title, the frontmatter and the type itself, so a
 * body that brings its own would give the note two. Null when it brings none.
 */
export function newBodyProblem(types: TypeDefinitions, title: string, body: string): string | null {
  const { raw } = splitFrontmatter(body.trimStart())
  if (raw !== null && raw.trim() !== '' && parseFrontmatter(raw).warning === undefined) {
    return 'opens with frontmatter: pass those values as `type`, `tags` and `properties`'
  }
  const heading = openingHeading(body)
  if (heading !== null && foldKey(heading) !== foldKey(title)) {
    return `opens with the title "${heading}", but the note is called "${title}": start it after the title, with ## for its sections`
  }
  const typed = membershipLineTags(body).find(
    (tag) => types.has(typeKey(tag)) || typeOfOldTag(types, tag) !== undefined,
  )
  return typed === undefined
    ? null
    : `gives the note its type in a line of tags (#${typed}): pass it as \`type\``
}

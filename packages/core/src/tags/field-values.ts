import { isIsoDate } from '@kore/utils'
import { wikiNoteReference } from '../graph/note-reference'
import { isTagName } from '../markdown/extract'
import { isEmailValue, parseRating } from './property-values'
import {
  RESERVED_FRONTMATTER_KEYS,
  relationTarget,
  type TagProperty,
  type TagPropertyType,
} from './tag-type'
import {
  bareTag,
  isLinkField,
  isOfType,
  requiredTarget,
  typeKey,
  type TypeDefinition,
  type TypeDefinitions,
  typeOfOldTag,
} from './type-contract'

/**
 * Whether the values of a note fit the fields of its types, told field by
 * field in words an agent can act on. Pure: the caller looks up the notes the
 * links reach.
 */

/** What a field takes: one value, a list, or none because Kore works it out. */
export type FieldArity = 'one' | 'many' | 'computed'

/** How the values of one kind of field are judged. */
interface FieldKind {
  readonly arity: FieldArity
  /** What it takes, in words. */
  readonly expected: string
  /** Whether one value (an item, for a list) fits. */
  readonly fits: (value: unknown, options: readonly string[]) => boolean
}

function isText(value: unknown): value is string {
  return typeof value === 'string' && value.trim() !== ''
}

/** Text, or a number that YAML read out of it (`2026`, a phone number). */
function isTextOrNumber(value: unknown): boolean {
  return isText(value) || (typeof value === 'number' && Number.isFinite(value))
}

function isLink(value: unknown): boolean {
  const target = typeof value === 'string' ? relationTarget(value) : null
  const reference = target === null ? null : wikiNoteReference(target)
  return reference !== null && reference.kind !== 'self'
}

const COMPUTED: FieldKind = {
  arity: 'computed',
  expected: 'nothing: Kore works it out',
  fits: () => false,
}
const DATE: FieldKind = {
  arity: 'one',
  expected: 'a date, YYYY-MM-DD',
  fits: (value) => typeof value === 'string' && isIsoDate(value),
}
const OPTION: FieldKind = {
  arity: 'one',
  expected: 'text',
  fits: (value, options) =>
    isTextOrNumber(value) && (options.length === 0 || options.includes(String(value))),
}
const LINK: FieldKind = { arity: 'one', expected: 'one link, "[[Note]]"', fits: isLink }

const FIELD_KINDS: Readonly<Record<TagPropertyType, FieldKind>> = {
  text: {
    arity: 'one',
    expected: 'text',
    fits: (value) => isTextOrNumber(value) || typeof value === 'boolean',
  },
  number: {
    arity: 'one',
    expected: 'a number',
    fits: (value) => typeof value === 'number' && Number.isFinite(value),
  },
  rating: {
    arity: 'one',
    expected: 'a whole number from 1 to 5',
    fits: (value) => typeof value === 'number' && parseRating(value) !== null,
  },
  checkbox: {
    arity: 'one',
    expected: 'true or false',
    fits: (value) => typeof value === 'boolean',
  },
  date: DATE,
  created: DATE,
  select: OPTION,
  status: OPTION,
  multiselect: { ...OPTION, arity: 'many', expected: 'a list of texts' },
  relation: LINK,
  person: LINK,
  relations: { ...LINK, arity: 'many', expected: 'a list of links, ["[[Note]]"]' },
  files: { arity: 'many', expected: 'a list of file paths', fits: isText },
  url: {
    arity: 'one',
    expected: 'a web address',
    fits: (value) => isText(value) && !/\s/.test(value.trim()),
  },
  email: {
    arity: 'one',
    expected: 'an email address',
    fits: (value) => typeof value === 'string' && isEmailValue(value),
  },
  phone: { arity: 'one', expected: 'a phone number, as text', fits: isTextOrNumber },
  updated: COMPUTED,
  rollup: COMPUTED,
  reverse: COMPUTED,
  formula: COMPUTED,
}

/** Whether `property` takes one value, a list, or none. */
export function fieldArity({ type }: TagProperty): FieldArity {
  return FIELD_KINDS[type].arity
}

/** The options `property` chooses among; none for a field that takes anything. */
export function optionsOf({ type, options = [] }: TagProperty): readonly string[] {
  return FIELD_KINDS[type].fits === OPTION.fits ? options : []
}

/** What `property` takes, in words an agent can follow. */
export function expectedValue(property: TagProperty): string {
  const options = optionsOf(property)
  const { arity, expected } = FIELD_KINDS[property.type]
  if (options.length === 0) {
    return expected
  }
  return `${arity === 'many' ? 'a list of' : 'one of'}: ${options.join(', ')}`
}

/** A value that can't go where it was put. */
export interface FieldIssue {
  readonly field: string
  readonly problem: string
  readonly expected: string
  /** Values that would do, when they can be told. */
  readonly alternatives?: readonly string[]
}

function shown(value: unknown): string {
  return (JSON.stringify(value) ?? String(value)).slice(0, 80)
}

/** Why `property` can't hold `value`, or null when it can. */
export function fieldIssue(property: TagProperty, value: unknown): FieldIssue | null {
  const { arity, fits } = FIELD_KINDS[property.type]
  const issue = { field: property.key, expected: expectedValue(property) }
  if (arity === 'computed') {
    return { ...issue, problem: "can't be set" }
  }
  if (Array.isArray(value) !== (arity === 'many')) {
    const problem = arity === 'many' ? `takes a list, not ${shown(value)}` : 'takes one value'
    return { ...issue, problem }
  }
  const options = optionsOf(property)
  const items: readonly unknown[] = Array.isArray(value) ? value : [value]
  const wrong = items.find((item) => !fits(item, options))
  if (wrong === undefined) {
    return null
  }
  const meant = options.filter(
    (option) => typeof wrong === 'string' && option.toLowerCase() === wrong.trim().toLowerCase(),
  )
  return {
    ...issue,
    problem: `can't hold ${shown(wrong)}`,
    ...(meant.length === 0 ? {} : { alternatives: meant }),
  }
}

/** The values in `properties` their fields can't hold. A null clears a field, so any takes it. */
export function valueIssues(
  fields: ReadonlyMap<string, TagProperty>,
  properties: Readonly<Record<string, unknown>>,
): FieldIssue[] {
  return Object.entries(properties).flatMap(([key, value]) => {
    const property = fields.get(key)
    return property === undefined || value === null ? [] : (fieldIssue(property, value) ?? [])
  })
}

/**
 * A note's properties as its fields read them: a field left blank holds
 * nothing, and one value where a list goes is a list of one. The apps accept
 * both, so neither is a fault in a note that is already there.
 */
export function readValues(
  fields: ReadonlyMap<string, TagProperty>,
  properties: Readonly<Record<string, unknown>>,
): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(properties).flatMap(([key, value]) => {
      const property = fields.get(key)
      if (value === null || (typeof value === 'string' && value.trim() === '')) {
        return []
      }
      const isLoose =
        property !== undefined && fieldArity(property) === 'many' && !Array.isArray(value)
      return [[key, isLoose ? [value] : value]]
    }),
  )
}

/** The keys in `properties` no type declares, Kore's own (`aliases`, `icon`…) aside. */
export function undeclaredKeys(
  fields: ReadonlyMap<string, TagProperty>,
  properties: Readonly<Record<string, unknown>>,
): string[] {
  return Object.entries(properties)
    .filter(
      ([key, value]) => value !== null && !fields.has(key) && !RESERVED_FRONTMATTER_KEYS.has(key),
    )
    .map(([key]) => key)
}

/** A link a field holds. */
export interface FieldLink {
  readonly property: TagProperty
  /** As it is written, `[[Note|alias]]`. */
  readonly value: string
  /** What it names, `Note`. */
  readonly target: string
}

/** The links in `properties`, of the fields that take links and hold nothing wrong. */
export function linksIn(
  fields: ReadonlyMap<string, TagProperty>,
  properties: Readonly<Record<string, unknown>>,
): FieldLink[] {
  return Object.entries(properties).flatMap(([key, value]) => {
    const property = fields.get(key)
    if (property === undefined || !isLinkField(property) || fieldIssue(property, value) !== null) {
      return []
    }
    const items: readonly unknown[] = Array.isArray(value) ? value : [value]
    return items.flatMap((item) => {
      const target = typeof item === 'string' ? relationTarget(item) : null
      return typeof item === 'string' && target !== null ? [{ property, value: item, target }] : []
    })
  })
}

/**
 * What `properties` would change in a note that holds `held`: a value it has
 * already, or an item of a list it has, is not the writer's to answer for.
 */
export function newValues(
  properties: Readonly<Record<string, unknown>>,
  held: Readonly<Record<string, unknown>>,
): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(properties).flatMap(([key, value]) => {
      const had = held[key]
      if (JSON.stringify(value) === JSON.stringify(had)) {
        return []
      }
      const items = new Set(Array.isArray(had) ? had : [had])
      return [[key, Array.isArray(value) ? value.filter((item) => !items.has(item)) : value]]
    }),
  )
}

/** A note a link may mean: where it is, and the tags that say what it is. */
export interface ReachedNote {
  readonly path: string
  readonly tags: readonly string[]
}

/** The link that reaches the note at `path` and no other. */
export function pathLink(path: string): string {
  const bare = path.replace(/\.md$/i, '')
  // What follows a dot in a name, `Dr. Rossi`, reads as the file's extension.
  const target = bare.split('/').at(-1)?.includes('.') === true ? path : bare
  // A bare name could be a title; a leading `/` makes it the file at the root.
  return target.includes('/') ? `[[${target}]]` : `[[/${target}]]`
}

/**
 * What is wrong with where `link` leads, given the notes it may mean: several
 * do, or the one that does is of the wrong type. Reaching none is no fault:
 * the note may be private, or not written yet.
 */
export function linkIssue(
  types: TypeDefinitions,
  { property, value }: FieldLink,
  reached: readonly ReachedNote[],
): FieldIssue | null {
  const [note, another] = reached
  if (note === undefined) {
    return null
  }
  const field = property.key
  if (another !== undefined) {
    return {
      field,
      problem: `several notes answer to ${value}`,
      expected: 'a link by path, which means one note',
      alternatives: reached.map(({ path }) => pathLink(path)),
    }
  }
  const target = requiredTarget(types, property)
  return target === null || note.tags.some((tag) => isOfType(types, tag, target))
    ? null
    : {
        field,
        problem: `${value} leads to ${note.path}, which is not of the type ${target}`,
        expected: `a link to a note of the type ${target}`,
      }
}

/** A note's tags as they go in its frontmatter, and the types among them. */
export interface NoteTyping {
  readonly tags: readonly string[]
  readonly types: readonly TypeDefinition[]
  readonly issues: readonly FieldIssue[]
}

/** The names a `tags` property holds: a list, or one text with commas or spaces between them. */
export function tagItems(value: unknown): readonly unknown[] {
  if (value === undefined || value === null) {
    return []
  }
  if (typeof value === 'string') {
    return value.split(/[\s,]+/u).filter((tag) => tag !== '')
  }
  return Array.isArray(value) ? value : [value]
}

function tagIssue(types: TypeDefinitions, tag: unknown): FieldIssue | null {
  if (typeof tag !== 'string' || !isTagName(bareTag(tag))) {
    return {
      field: 'tags',
      problem: `${shown(tag)} is not a tag name`,
      expected: 'a letter, then letters, digits, /, _ or -',
    }
  }
  const meant = typeOfOldTag(types, tag)
  return meant === undefined
    ? null
    : {
        field: 'tags',
        problem: `${tag} is not how this vault names the type`,
        expected: 'the name list_types gives',
        alternatives: [meant.name],
      }
}

/**
 * `tags` as an agent gives them, in the vault's own spelling and each once.
 * Those among `kept`, which the note already has, are not judged.
 */
export function typingOf(
  types: TypeDefinitions,
  tags: readonly unknown[],
  kept: readonly string[] = [],
): NoteTyping {
  const known = new Set(kept.map(typeKey))
  const issues = tags.flatMap((tag) =>
    known.has(typeKey(String(tag))) ? [] : (tagIssue(types, tag) ?? []),
  )
  const written = new Map<string, string>()
  for (const item of tags) {
    const tag = bareTag(String(item))
    const key = typeKey(tag)
    if (!written.has(key)) {
      written.set(key, types.get(key)?.name ?? tag)
    }
  }
  return {
    tags: [...written.values()],
    types: [...written.keys()].flatMap((key) => types.get(key) ?? []),
    issues,
  }
}

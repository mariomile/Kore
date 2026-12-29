import { collisionStem, noteFileStemForTitle, notePath } from '@kore/core/graph/paths'
import { getVaultLayout } from '@kore/core/graph/vault-layout'
import { splitFrontmatter } from '@kore/core/markdown/frontmatter'
import { foldKey } from '@kore/core/markdown/keys'
import { expandTemplatePlaceholders, formatMoment } from '@kore/core/markdown/template-placeholders'
import { type FieldIssue, tagItems, typingOf } from '@kore/core/tags/field-values'
import {
  newBodyProblem,
  type TypeDefinition,
  type TypeDefinitions,
} from '@kore/core/tags/type-contract'
import { typedNoteFolder } from '@kore/core/tags/type-folder'
import type { Caller } from './caller'
import { newNoteSource } from './edits'
import { isNoteFolder } from './note'
import { commitNote } from './note-writes'
import type { NoteStore, WritePrecondition } from './store'
import { ToolError } from './tool-error'
import { checkedValues, type FieldWarning, startingFields } from './type-check'
import { requireSchema, requireType } from './vault-types'

/**
 * `create_note`: a note of the vault's types, right the first time. It is
 * drafted as the apps would make it (the type's tag, folder, starting values
 * and template), checked, and written only if the types still are what it was
 * checked against.
 */

/** Drafts made, each on the vault as it then is, before a write that keeps losing races is given up. */
const CREATE_ATTEMPTS = 5

/** File names looked at for one title: `Plan`, `Plan-2`, … */
const NAMES_TRIED = 20

/** What an agent asks for. */
export interface NewNote {
  readonly title: string
  readonly body: string
  readonly type: string | undefined
  /** The revision `get_type_schema` gave for `type`. */
  readonly schemaRevision: string | undefined
  readonly tags: readonly string[]
  readonly properties: Readonly<Record<string, unknown>>
  /** Where to put it, instead of the type's folder or the vault's. */
  readonly folder: string | undefined
}

/** What `create_note` answers. */
export interface CreatedNote {
  readonly path: string
  readonly title: string
  readonly tags: readonly string[]
  readonly warnings?: readonly FieldWarning[]
}

/** A note ready to be written under a free file name. */
interface NoteDraft {
  readonly source: string
  readonly pathFor: (stem: string) => string
  readonly tags: readonly string[]
  readonly warnings: readonly FieldWarning[]
  readonly basedOn: readonly WritePrecondition[]
}

/** The text a new note of `types` starts with when its author gives none: the type's template. */
async function templateText(
  store: NoteStore,
  types: readonly TypeDefinition[],
  title: string,
): Promise<string> {
  const path = types.flatMap(({ type }) => type.template ?? [])[0]
  const template = path === undefined ? null : await store.get(path)
  if (template === null) {
    return ''
  }
  const now = new Date(store.now())
  const { templateDateFormat, templateTimeFormat } = getVaultLayout()
  return expandTemplatePlaceholders(splitFrontmatter(template.source).body, {
    title,
    date: formatMoment(now, templateDateFormat ?? 'YYYY-MM-DD'),
    dateIso: formatMoment(now, 'YYYY-MM-DD'),
    time: formatMoment(now, templateTimeFormat ?? 'HH:mm'),
    now,
  })
}

/** Where a note of `types` goes: the folder asked for, the type's own, or the vault's for new notes. */
function placeOf(
  folder: string | undefined,
  types: readonly TypeDefinition[],
): (stem: string) => string {
  const home = types.flatMap(({ type }) => type.folder ?? [])[0]
  if (folder !== undefined) {
    return (stem) => `${folder}/${stem}.md`
  }
  return home !== undefined && isNoteFolder(typedNoteFolder(home, 'note'))
    ? (stem) => `${typedNoteFolder(home, stem)}/${stem}.md`
    : notePath
}

/** The type asked for, at the revision its schema was read at. */
async function askedType(
  types: TypeDefinitions,
  { type, schemaRevision }: NewNote,
): Promise<TypeDefinition | null> {
  if (type === undefined) {
    if (schemaRevision !== undefined) {
      throw new ToolError('`schema_revision` goes with the `type` it was read for')
    }
    return null
  }
  const asked = requireType(types, type)
  if (schemaRevision !== undefined) {
    await requireSchema(types, asked, schemaRevision)
  }
  return asked
}

/** What in the call would give the note two titles, two frontmatters, or a type outside of it. */
function shapeIssues(types: TypeDefinitions, { title, body, properties }: NewNote): FieldIssue[] {
  const problem = newBodyProblem(types, title, body)
  const named = properties['title']
  return [
    ...(problem === null
      ? []
      : [{ field: 'body', problem, expected: 'the Markdown under the title' }]),
    ...(named === undefined || (typeof named === 'string' && foldKey(named) === foldKey(title))
      ? []
      : [{ field: 'title', problem: "is not the note's title", expected: title }]),
  ]
}

async function draftNote(store: NoteStore, note: NewNote): Promise<NoteDraft> {
  const { title, body, folder, properties } = note
  const types = await store.tags.types()
  const asked = await askedType(types, note)
  const { tags: propertyTags, ...given } = properties
  const typing = typingOf(types, [
    ...(asked === null ? [] : [asked.name]),
    ...note.tags,
    ...tagItems(propertyTags),
  ])
  const issues = [...shapeIssues(types, note), ...typing.issues]
  const { warnings, basedOn } = await checkedValues(store, types, { ...typing, issues }, given)
  const starting = startingFields(store, types, typing.types, (key) => given[key] === undefined)
  const text = body.trim() === '' ? await templateText(store, typing.types, title) : body
  const isUntyped = types.size > 0 && typing.types.length === 0
  return {
    source: newNoteSource(title, text, {
      ...(typing.tags.length === 0 ? {} : { tags: typing.tags }),
      ...starting.values,
      ...given,
    }),
    pathFor: placeOf(folder, typing.types),
    tags: typing.tags,
    warnings: [
      ...(isUntyped ? [{ field: 'type', problem: 'the note has no type: see list_types' }] : []),
      ...starting.warnings,
      ...warnings,
    ],
    basedOn,
  }
}

/** The first path no live note has for `title`, a suffix at a time. */
async function freePath(
  store: NoteStore,
  title: string,
  pathFor: (stem: string) => string,
): Promise<string> {
  const stem = noteFileStemForTitle(title)
  const paths = Array.from({ length: NAMES_TRIED }, (_, index) =>
    pathFor(collisionStem(stem, index + 1)),
  )
  const taken = await store.versions(paths)
  const free = paths.find((path) => !taken.has(path))
  if (free === undefined) {
    throw new ToolError(`No free file name for "${title}".`, 'ALREADY_EXISTS')
  }
  return free
}

/** Refuse a title that a live note has. */
async function requireNewTitle(store: NoteStore, title: string): Promise<void> {
  const taken = await store.byTitle(title)
  if (taken !== null) {
    throw new ToolError(
      `A note titled "${title}" already exists. Use append_to_note or edit_note.`,
      'ALREADY_EXISTS',
      { path: taken.path, revision: taken.version },
    )
  }
}

/** Write a new note under a free file name for its title, which no other note has. */
export async function createNote(
  store: NoteStore,
  note: NewNote,
  caller: Caller,
): Promise<CreatedNote> {
  const { title } = note
  for (let attempt = 1; attempt <= CREATE_ATTEMPTS; attempt += 1) {
    await requireNewTitle(store, title)
    const { source, tags, warnings, basedOn, pathFor } = await draftNote(store, note)
    const path = await freePath(store, title, pathFor)
    const created = { path, title, tags, ...(warnings.length === 0 ? {} : { warnings }) }
    const record = { kind: 'create', path, title } as const
    const write = { path, source, baseVersion: 0, basedOn, newTitle: title }
    if (await commitNote(store, write, caller, record, created)) {
      return created
    }
  }
  throw new ToolError(
    'The vault kept changing while the note was made. Nothing was written: try again.',
    'CONTENDED',
  )
}

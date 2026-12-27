import { pathLink } from '@kore/core/tags/field-values'
import { fieldsOf, isLinkField, requiredTarget } from '@kore/core/tags/type-contract'
import { candidatesFor } from './field-links'
import { isNoteFolder } from './note'
import { noteReport } from './note-report'
import { type Tool, limitArg, limitSchema, READS, requiredArg, stringArg, stringsArg } from './tool'
import { ToolError } from './tool-error'
import { requireType, typeSchema, typeSummary } from './vault-types'

const typeArgSchema = {
  type: 'string',
  description: 'A type name from list_types',
}

/** Folders one report may leave out: each costs a query. */
const MAX_SKIPPED = 20

/** A folder of the vault as an agent names it, without the slashes around it. */
function folderNamed(name: string): string {
  const folder = name
    .normalize('NFC')
    .trim()
    .replaceAll(/^\/+|\/+$/g, '')
  if (!isNoteFolder(folder)) {
    throw new ToolError(`"${name}" is not a folder of the vault, such as "projects/acme"`)
  }
  return folder
}

/** The tools that tell an agent what a note may be before it writes one. */
export const TYPE_TOOLS: readonly Tool[] = [
  {
    name: 'list_types',
    description:
      "The kinds of note this vault has, read live from the user's own definitions in `tags/`: the exact name of each, what it is for, other names it answers to. Never make up a type or an old-style `type/…` tag.",
    inputSchema: { type: 'object', properties: {} },
    annotations: READS,
    run: async (store) => ({
      types: await Promise.all([...(await store.tags.types()).values()].map(typeSummary)),
    }),
  },
  {
    name: 'get_type_schema',
    description:
      'What a note of one type holds: its fields (key, what each takes, the options, the type of note a link must lead to, the default), the folder new notes go in, and `schema_revision` to pass to create_note. No field is mandatory: fill the ones you know, never guess.',
    inputSchema: { type: 'object', properties: { type: typeArgSchema }, required: ['type'] },
    annotations: READS,
    run: async (store, args) => {
      const types = await store.tags.types()
      return await typeSchema(types, requireType(types, requiredArg(args, 'type')))
    },
  },
  {
    name: 'resolve_relation_candidates',
    description:
      'The existing notes a link field may lead to, for a name or a few words: only notes of the type the field asks for, each with `link`, the exact value to write. None means there is no such note yet: leave the field empty or ask, never invent one.',
    inputSchema: {
      type: 'object',
      properties: {
        type: typeArgSchema,
        field: { type: 'string', description: 'The key of a link field of that type' },
        query: { type: 'string', description: 'The name or words to look for' },
        limit: limitSchema(5),
      },
      required: ['type', 'field', 'query'],
    },
    annotations: READS,
    run: async (store, args) => {
      const types = await store.tags.types()
      const type = requireType(types, requiredArg(args, 'type'))
      const key = requiredArg(args, 'field')
      const links = [...fieldsOf([type]).values()].filter(isLinkField)
      const property = links.find((field) => field.key === key)
      if (property === undefined) {
        throw new ToolError(`"${key}" is not a link field of ${type.name}.`, 'VALIDATION', {
          fields: links.map((field) => field.key),
        })
      }
      const target = requiredTarget(types, property)
      const limit = limitArg(args, 5, 20)
      const notes = await candidatesFor(store, types, target, requiredArg(args, 'query'), limit)
      return {
        target,
        candidates: notes.map((note) => ({
          link: pathLink(note.path),
          title: note.title,
          tags: note.tags.split(' ').filter((tag) => tag !== ''),
          updatedAt: note.updatedAt,
        })),
      }
    },
  },
  {
    name: 'check_notes',
    description:
      "Where notes and the vault's types disagree, a page at a time; it changes nothing. `defect`: a value a field cannot hold, a link to several notes or to the wrong type, frontmatter that is not YAML. `old_form`: an old type name or several types, fine when it was written. `untyped`: notes with no type, which may be meant. Show the user before you mend many, and pass in `skip` the folders the contract calls read-only. Go on with nextCursor until it is null.",
    inputSchema: {
      type: 'object',
      properties: {
        folder: { type: 'string', description: 'Only notes in this folder' },
        skip: { type: 'array', items: { type: 'string' }, description: 'Folders to leave out' },
        cursor: { type: 'string', description: 'nextCursor of the page before' },
        limit: { type: 'integer', minimum: 1, description: 'Notes to look at (default 30)' },
      },
    },
    annotations: READS,
    run: async (store, args) => {
      const folder = stringArg(args, 'folder')?.trim() ?? ''
      const skip = stringsArg(args, 'skip').map(folderNamed)
      if (skip.length > MAX_SKIPPED) {
        throw new ToolError(`\`skip\` takes at most ${MAX_SKIPPED} folders`)
      }
      return await noteReport(store, {
        folder: folder === '' ? '' : folderNamed(folder),
        skip,
        after: stringArg(args, 'cursor') ?? '',
        limit: limitArg(args, 30, 100),
      })
    },
  },
]

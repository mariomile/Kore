import { z } from 'zod'
import { pathLink } from '@kore/core/tags/field-values'
import { fieldsOf, isLinkField, requiredTarget } from '@kore/core/tags/type-contract'
import { candidatesFor } from './field-links'
import { isNoteFolder } from './note'
import { noteReport } from './note-report'
import {
  type Tool,
  NOT_A_FOLDER,
  cloudTool,
  filled,
  folderArg,
  limitArg,
  optional,
  placeArg,
} from './tool'
import { ToolError } from './tool-error'
import { requireType, typeSchema, typeSummary } from './vault-types'

const typeArg = filled.describe('From list_types')

/** Folders one report may leave out: each costs a query. */
const MAX_SKIPPED = 20

/** The tools that tell an agent what a note may be before it writes one. */
export const TYPE_TOOLS: readonly Tool[] = [
  cloudTool({
    name: 'list_types',
    description:
      'The kinds of note this vault has, as the user defined them: the exact name of each, what it is for, other names it answers to. Never make up a type or a `type/…` tag.',
    input: {},
    writes: false,
    run: async (store) => ({
      types: await Promise.all([...(await store.tags.types()).values()].map(typeSummary)),
    }),
  }),
  cloudTool({
    name: 'get_type_schema',
    description:
      'What a note of one type holds: its fields, the folder new notes go in, and `schema_revision` for create_note. No field is mandatory: fill the ones you know, never guess.',
    input: { type: typeArg },
    writes: false,
    run: async (store, { type }) => {
      const types = await store.tags.types()
      return await typeSchema(types, requireType(types, type))
    },
  }),
  cloudTool({
    name: 'resolve_relation_candidates',
    description:
      'The notes a link field may lead to, by a name or a few words, each with `link`, the exact value to write. None: leave the field empty or ask, never invent one.',
    input: {
      type: typeArg,
      field: filled.describe('The key of a link field of that type'),
      query: filled.describe('The name or words to look for'),
      limit: limitArg(5, 20),
    },
    writes: false,
    run: async (store, { type: typeName, field: key, query, limit }) => {
      const types = await store.tags.types()
      const type = requireType(types, typeName)
      const links = [...fieldsOf([type]).values()].filter(isLinkField)
      const property = links.find((field) => field.key === key)
      if (property === undefined) {
        throw new ToolError(`"${key}" is not a link field of ${type.name}.`, 'VALIDATION', {
          fields: links.map((field) => field.key),
        })
      }
      const target = requiredTarget(types, property)
      const notes = await candidatesFor(store, types, target, query, limit)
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
  }),
  cloudTool({
    name: 'check_notes',
    description:
      "Where notes and the vault's types disagree, a page at a time. `defect`: a value a field cannot hold, a link to several notes or the wrong type, frontmatter that is not YAML. `old_form`: an old type name or several types, no mistake. `untyped`: no type, maybe meant. Show the user before you mend many, and `skip` folders the contract calls read-only.",
    input: {
      folder: optional(
        placeArg
          .refine((folder) => folder === '' || isNoteFolder(folder), NOT_A_FOLDER)
          .describe('Only notes in this folder'),
      ),
      skip: optional(z.array(folderArg).max(MAX_SKIPPED).describe('Folders to leave out')),
      cursor: optional(z.string().describe('nextCursor of the page before')),
      limit: limitArg(30, 100, 'Notes to look at (default 30)'),
    },
    writes: false,
    run: async (store, { folder = '', skip = [], cursor = '', limit }) =>
      await noteReport(store, { folder, skip, after: cursor, limit }),
  }),
]

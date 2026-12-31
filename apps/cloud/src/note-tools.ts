import { z } from 'zod'
import { appendBlock, patchProperties, replacePassage } from './edits'
import { InvalidFrontmatterError } from '@kore/core/markdown/frontmatter'
import { refuseApproval } from '@kore/core/tasks/task-vault'
import { linkingNotes, moveNote } from './move-note'
import { createNote } from './new-note'
import { rewrite } from './note-writes'
import {
  type Tool,
  NOT_A_FOLDER,
  cloudTool,
  expectedRevisionArg,
  filled,
  folderArg,
  listArg,
  noteArg,
  optional,
  whyArg,
} from './tool'
import { ToolError } from './tool-error'
import { checkPatch } from './type-check'

/** {@link patchProperties}, refused on frontmatter that is not YAML. */
function patchedProperties(...change: Parameters<typeof patchProperties>): string {
  try {
    return patchProperties(...change)
  } catch (cause) {
    if (cause instanceof InvalidFrontmatterError) {
      throw new ToolError(
        "The note's frontmatter is not valid YAML, so its properties can't be changed. Nothing was written: ask the user to fix the note in Kore.",
      )
    }
    throw cause
  }
}

/** Frontmatter values by their keys. */
const valuesArg = z.record(z.string(), z.unknown())

/** The tools that write notes. */
export const NOTE_TOOLS: readonly Tool[] = [
  cloudTool({
    name: 'append_to_note',
    description: 'Append a Markdown block to the end of an existing note, after one blank line.',
    input: {
      note: noteArg,
      markdown: filled,
      expected_revision: expectedRevisionArg,
      why: whyArg,
    },
    writes: true,
    run: async (store, { note, markdown, expected_revision: expectedRevision }, caller) =>
      await rewrite(
        store,
        { note, expectedRevision },
        ({ path, source }) => ({
          source: appendBlock(source, markdown),
          change: { kind: 'append', markdown },
          result: { path },
        }),
        caller,
      ),
  }),
  cloudTool({
    name: 'edit_note',
    description:
      "Replace one passage of a note's body. Read the note first and copy oldText exactly, whitespace included, with enough words around it to occur once: missing or repeated, nothing is written. For frontmatter use set_properties.",
    input: {
      note: noteArg,
      oldText: z
        .string()
        .describe('The text to replace, as it is now. Empty: newText goes at the end.'),
      newText: z.string(),
      expected_revision: expectedRevisionArg,
      why: whyArg,
    },
    writes: true,
    run: async (store, args, caller) => {
      const { note, oldText, newText, expected_revision: expectedRevision } = args
      return await rewrite(
        store,
        { note, expectedRevision },
        ({ path, source }) => {
          const edited = replacePassage(source, oldText, newText)
          if ('refused' in edited) {
            throw new ToolError(
              edited.refused === 'missing'
                ? 'oldText does not occur in the note. Read it again and copy the passage exactly.'
                : 'oldText occurs more than once. Include more surrounding words so it is unique.',
            )
          }
          refuseApproval(source, edited.source)
          return {
            source: edited.source,
            change: { kind: 'edit', oldText, newText },
            result: { path },
          }
        },
        caller,
      )
    },
  }),
  cloudTool({
    name: 'create_note',
    description:
      'Create a note of a type from list_types, with the properties get_type_schema describes. An unknown type, a value a field cannot hold, or a link that is ambiguous or to the wrong type of note is refused field by field, writing nothing. Fails if a note with that title exists.',
    input: {
      title: filled,
      type: optional(z.string().describe('From list_types; left out when none fits')),
      schema_revision: optional(
        z.string().describe('From get_type_schema; refused, with the new schema, if it changed'),
      ),
      properties: optional(
        valuesArg.describe('Values by field key; lists as arrays, links as "[[Note]]"'),
      ),
      body: optional(
        z.string().describe('Markdown under the title; left out, the template of the type'),
      ),
      tags: listArg('Tags beside the type'),
      why: whyArg,
      folder: optional(
        z
          .string()
          .refine((path) => !path.startsWith('/'), NOT_A_FOLDER)
          .pipe(folderArg)
          .describe('Such as `projects/acme`; left out, the one of its type'),
      ),
    },
    writes: true,
    run: async (store, args, caller) => {
      const { title, type, schema_revision: schemaRevision, tags, folder } = args
      const { properties = {}, body = '' } = args
      return await createNote(
        store,
        { title: title.trim(), folder, body, type, schemaRevision, tags, properties },
        caller,
      )
    },
  }),
  cloudTool({
    name: 'set_properties',
    description:
      'Set or remove frontmatter properties of a note, checked against its types as in create_note. To give a note its type, set `tags` to all its tags, the type among them.',
    input: {
      note: noteArg,
      set: optional(valuesArg.describe('Values by key; lists as arrays')),
      unset: listArg('Keys to remove'),
      expected_revision: expectedRevisionArg,
      why: whyArg,
    },
    writes: true,
    run: async (store, args, caller) => {
      const { note, set: given = {}, unset, expected_revision: expectedRevision } = args
      if (Object.keys(given).length === 0 && unset.length === 0) {
        throw new ToolError('Pass `set`, `unset`, or both.')
      }
      return await rewrite(
        store,
        { note, expectedRevision },
        async ({ path, source }) => {
          const { set, warnings, basedOn } = await checkPatch(store, source, given, unset)
          return {
            source: patchedProperties(source, set, unset),
            change: { kind: 'properties', keys: [...Object.keys(set), ...unset] },
            result: { path, ...(warnings.length === 0 ? {} : { warnings }) },
            basedOn,
          }
        },
        caller,
      )
    },
  }),
  cloudTool({
    name: 'move_note',
    description: `Move or rename a note, and the links to its old path or name in at most ${linkingNotes}: \`rewritten\` lists them, \`failed\` those that may still link to the old one, and why, to fix with edit_note. Fails, moving nothing, when \`from\` is not a note or \`to\` exists. A link by title still resolves.`,
    input: {
      from: filled.describe('Its path now, such as `inbox/plan.md`'),
      to: filled.describe('Its new path in the vault, ending in .md'),
      expected_revision: expectedRevisionArg,
      why: whyArg,
    },
    writes: true,
    run: async (store, { from, to, expected_revision: expectedRevision }, caller) =>
      await moveNote(store, from.trim(), to.trim(), caller, { logsRun: true, expectedRevision }),
  }),
]

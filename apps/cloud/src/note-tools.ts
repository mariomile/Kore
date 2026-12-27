import { appendBlock, patchProperties, replacePassage } from './edits'
import { InvalidFrontmatterError } from '@kore/core/markdown/frontmatter'
import { refuseApproval } from '@kore/core/tasks/task-vault'
import { linkingNotes, moveNote } from './move-note'
import { isNoteFolder } from './note'
import { createNote } from './new-note'
import { rewrite } from './note-writes'
import {
  type Args,
  type Tool,
  WRITES,
  expectedRevision,
  expectedRevisionSchema,
  noteSchema,
  recordArg,
  requiredArg,
  stringArg,
  stringsArg,
  noteTarget,
  whySchema,
} from './tool'
import { ToolError } from './tool-error'
import { checkPatch } from './type-check'

/** `create_note`'s `folder`, trimmed of a trailing `/`, or undefined for the vault's new-note folder. */
function noteFolder(args: Args): string | undefined {
  const value = stringArg(args, 'folder')
  if (value === undefined) {
    return undefined
  }
  const folder = value.trim().replace(/\/$/, '').normalize('NFC')
  if (!isNoteFolder(folder)) {
    throw new ToolError(
      `\`folder\` must be a vault-relative path such as "projects/acme": no "..", leading "/", backslash, or hidden (dot) segment. Got "${value}".`,
    )
  }
  return folder
}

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

/** The tools that write notes. */
export const NOTE_TOOLS: readonly Tool[] = [
  {
    name: 'append_to_note',
    description: 'Append a Markdown block to the end of an existing note, after one blank line.',
    inputSchema: {
      type: 'object',
      properties: {
        note: noteSchema,
        markdown: { type: 'string' },
        expected_revision: expectedRevisionSchema,
        why: whySchema,
      },
      required: ['note', 'markdown'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      const markdown = requiredArg(args, 'markdown')
      return await rewrite(
        store,
        noteTarget(args),
        ({ path, source }) => ({
          source: appendBlock(source, markdown),
          change: { kind: 'append', markdown },
          result: { path },
        }),
        caller,
      )
    },
  },
  {
    name: 'edit_note',
    description:
      "Replace one passage of a note's body. Read the note first and copy oldText exactly, whitespace included, with enough words around it to occur once: when it is missing or repeated nothing is written, so read again and retry. For frontmatter use set_properties.",
    inputSchema: {
      type: 'object',
      properties: {
        note: noteSchema,
        oldText: {
          type: 'string',
          description: 'The text to replace, as it is now. Empty: newText goes at the end.',
        },
        newText: { type: 'string' },
        expected_revision: expectedRevisionSchema,
        why: whySchema,
      },
      required: ['note', 'oldText', 'newText'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      const oldText = stringArg(args, 'oldText') ?? ''
      const newText = stringArg(args, 'newText')
      if (newText === undefined) {
        throw new ToolError('`newText` is required')
      }
      return await rewrite(
        store,
        noteTarget(args),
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
  },
  {
    name: 'create_note',
    description:
      'Create a note of a type from list_types, with the properties get_type_schema describes. It is checked first: an unknown type, a value a field cannot hold, or a link that is ambiguous or leads to the wrong type of note is refused field by field, writing nothing. Fails if a note with that title exists.',
    inputSchema: {
      type: 'object',
      properties: {
        title: { type: 'string' },
        type: {
          type: 'string',
          description: 'A type name from list_types; left out when none fits',
        },
        schema_revision: {
          type: 'string',
          description:
            'From get_type_schema: refused, with the new schema, if the type changed since',
        },
        properties: {
          type: 'object',
          description: 'Values by field key; lists as arrays, links as "[[Note]]"',
        },
        body: {
          type: 'string',
          description: 'Markdown under the title, without it. Left out: the template of the type',
        },
        tags: {
          type: 'array',
          items: { type: 'string' },
          description: 'Tags beside the type',
        },
        why: whySchema,
        folder: {
          type: 'string',
          description:
            'A folder in the vault, such as `projects/acme`; left out, the one of its type',
        },
      },
      required: ['title'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      const title = requiredArg(args, 'title').trim()
      const folder = noteFolder(args)
      const taken = await store.byTitle(title)
      if (taken !== null) {
        throw new ToolError(
          `A note titled "${title}" already exists. Use append_to_note or edit_note.`,
          'ALREADY_EXISTS',
          { path: taken.path, revision: taken.version },
        )
      }
      return await createNote(
        store,
        {
          title,
          folder,
          body: stringArg(args, 'body') ?? '',
          type: stringArg(args, 'type'),
          schemaRevision: stringArg(args, 'schema_revision'),
          tags: stringsArg(args, 'tags'),
          properties: recordArg(args, 'properties'),
        },
        caller,
      )
    },
  },
  {
    name: 'set_properties',
    description:
      'Set or remove frontmatter properties of a note. Values are checked against its types, as in create_note: one that does not fit is refused, writing nothing. To give a note its type, set `tags` to all its tags, the type among them.',
    inputSchema: {
      type: 'object',
      properties: {
        note: noteSchema,
        set: { type: 'object', description: 'Values by key; lists as arrays' },
        unset: { type: 'array', items: { type: 'string' }, description: 'Keys to remove' },
        expected_revision: expectedRevisionSchema,
        why: whySchema,
      },
      required: ['note'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      const given = recordArg(args, 'set')
      const unset = stringsArg(args, 'unset')
      if (Object.keys(given).length === 0 && unset.length === 0) {
        throw new ToolError('Pass `set`, `unset`, or both.')
      }
      return await rewrite(
        store,
        noteTarget(args),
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
  },
  {
    name: 'move_note',
    description: `Move or rename a note, and the links to its old path or name in at most ${linkingNotes}: \`rewritten\` lists them, \`failed\` names any note that may still link to the old one, with the reason, for you to fix with edit_note. Fails, moving nothing, when \`from\` is not a note or \`to\` exists. A link by title still resolves.`,
    inputSchema: {
      type: 'object',
      properties: {
        from: { type: 'string', description: 'Its path now, such as `inbox/plan.md`' },
        to: {
          type: 'string',
          description: 'Its new path in the vault, ending in .md',
        },
        expected_revision: expectedRevisionSchema,
        why: whySchema,
      },
      required: ['from', 'to'],
    },
    annotations: WRITES,
    run: async (store, args, caller) => {
      return await moveNote(
        store,
        requiredArg(args, 'from').trim(),
        requiredArg(args, 'to').trim(),
        caller,
        { logsRun: true, expectedRevision: expectedRevision(args) },
      )
    },
  },
]

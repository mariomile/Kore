import { appendBlock, patchProperties, replacePassage } from './edits'
import { InvalidFrontmatterError } from '@kore/core/markdown/frontmatter'
import { refuseApproval } from '@kore/core/tasks/task-vault'
import { linkingNotes, moveNote } from './move-note'
import { followFrom, neighborhood, sameTitle } from './note-links'
import { isNoteFolder } from './note'
import { createNote } from './new-note'
import { resolveNote, rewrite } from './note-writes'
import {
  type Args,
  type Tool,
  WRITES,
  expectedRevision,
  expectedRevisionSchema,
  limitArg,
  limitSchema,
  noteSchema,
  READS,
  recordArg,
  requiredArg,
  stringArg,
  stringsArg,
  noteTarget,
  whySchema,
} from './tool'
import { ToolError } from './tool-error'
import { checkPatch } from './type-check'
import { vaultContract } from './vault-contract'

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

/** The tools that read and write notes. */
export const NOTE_TOOLS: readonly Tool[] = [
  {
    name: 'vault_guide',
    description:
      "Start here, once per session, before reading or writing. Returns the vault's agent contract (the user's rules for every agent: where memory, decisions and new notes go, what not to touch; null when the vault has none) and a map of its folders with note counts. Follow the contract over your own defaults.",
    inputSchema: { type: 'object', properties: {} },
    annotations: READS,
    run: async (store) => {
      const contract = await vaultContract(store)
      return {
        contract: contract === null ? null : { path: contract.path, text: contract.source },
        folders: await store.folders(),
      }
    },
  },
  {
    name: 'search',
    description:
      'Full-text search over every note: titles weigh most, then tags, then body text. Words match regardless of accents and the last word matches as a prefix. Returns paths, titles and the matching passage.',
    inputSchema: {
      type: 'object',
      properties: { query: { type: 'string' }, limit: limitSchema(20) },
      required: ['query'],
    },
    annotations: READS,
    run: async (store, args) => {
      const results = await store.search(requiredArg(args, 'query'), limitArg(args, 20, 50))
      return { results }
    },
  },
  {
    name: 'read_note',
    description:
      "Read one note's full Markdown content, with its path, title, daily date and revision, and `follow`: up to five linked notes worth reading next, best first, each with why (the relation that ties it, a newer version, a link in the text). Follow the ones your task needs; note_neighborhood has the rest. `sameTitle` lists the paths of other notes with this title, when there are any: check you got the one you meant.",
    inputSchema: { type: 'object', properties: { note: noteSchema }, required: ['note'] },
    annotations: READS,
    run: async (store, args) => {
      const note = await resolveNote(store, requiredArg(args, 'note'))
      return {
        path: note.path,
        title: note.title,
        daily: note.daily,
        updatedAt: note.updatedAt,
        revision: note.version,
        content: note.source,
        follow: await followFrom(store, note),
        ...(await sameTitle(store, note)),
      }
    },
  },
  {
    name: 'note_neighborhood',
    description:
      'The notes linked with a note, in both directions, newest first: each with its path, title, type, and the relations that tie it in (the property a link is the value of, such as owner or project; null for a link in the text), `out` when this note names it and `in` when it names this note. Daily notes are included. Use it when the `follow` list of read_note is not enough.',
    inputSchema: {
      type: 'object',
      properties: {
        note: noteSchema,
        relation: { type: 'string', description: 'Only links under this property, e.g. project' },
        limit: limitSchema(30),
      },
      required: ['note'],
    },
    annotations: READS,
    run: async (store, args) => {
      const note = await resolveNote(store, requiredArg(args, 'note'))
      const relation = stringArg(args, 'relation') ?? null
      const { notes, isCut } = await neighborhood(store, note, relation)
      const shown = limitArg(args, 30, 100)
      return {
        path: note.path,
        title: note.title,
        truncated: isCut || notes.length > shown,
        notes: notes.slice(0, shown),
      }
    },
  },
  {
    name: 'recent_notes',
    description: 'The most recently updated notes, newest first.',
    inputSchema: { type: 'object', properties: { limit: limitSchema(20) } },
    annotations: READS,
    run: async (store, args) => {
      return { notes: await store.recent(limitArg(args, 20, 100)) }
    },
  },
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
          result: { path, appended: true },
        }),
        caller,
      )
    },
  },
  {
    name: 'edit_note',
    description:
      "Replace one exact passage of a note's body with new text (or append, when oldText is empty). read_note first and copy oldText verbatim, whitespace included, with enough surrounding words to occur exactly once. Nothing is written when oldText is missing or repeated, so an edit never overwrites a change made since you read the note: re-read and retry. Frontmatter is out of reach (use set_properties).",
    inputSchema: {
      type: 'object',
      properties: {
        note: noteSchema,
        oldText: {
          type: 'string',
          description:
            "The exact current text to replace, unique in the note's body. Empty string: append newText at the end.",
        },
        newText: {
          type: 'string',
          description: 'The replacement Markdown (or the text to append).',
        },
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
            result: { path, edited: true },
          }
        },
        caller,
      )
    },
  },
  {
    name: 'create_note',
    description:
      'Create a note: `type` (from list_types), `properties` as get_type_schema describes them, other `tags`, and the Markdown under the title. It is checked first: an unknown type, a value a field cannot hold, or a link that is ambiguous or leads to a note of the wrong type is refused field by field, writing nothing. It goes in the folder of its type, or the one the vault creates notes in, unless you pass `folder`. Fails if a note with that title already exists.',
    inputSchema: {
      type: 'object',
      properties: {
        title: { type: 'string' },
        type: { type: 'string', description: 'What the note is: a type name from list_types' },
        schema_revision: {
          type: 'string',
          description:
            'What get_type_schema gave you: refused with SCHEMA_CHANGED, and the new schema, when the type changed since',
        },
        properties: {
          type: 'object',
          description:
            'Values by field key; lists as arrays, links as "[[Note]]". A key the type does not have is kept, with a warning',
        },
        body: {
          type: 'string',
          description:
            'Markdown under the title, without the title itself. Left out, the note starts from the template of its type',
        },
        tags: {
          type: 'array',
          items: { type: 'string' },
          description: 'Tags beside the type. They go in the frontmatter',
        },
        why: whySchema,
        folder: {
          type: 'string',
          description:
            'Vault-relative folder for the note instead of the one of its type, such as `projects/acme`. No `..`, leading `/`, backslash, or hidden (dot) segment',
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
      'Set or remove frontmatter properties on a note; the rest of the note is kept byte for byte. Values are held against the types the note has (get_type_schema) as create_note does: one that does not fit is refused, writing nothing. To give a note its type, set `tags` to all its tags, the type among them: the starting values of the type come with it.',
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
            result: { path, updated: true, ...(warnings.length === 0 ? {} : { warnings }) },
            basedOn,
          }
        },
        caller,
      )
    },
  },
  {
    name: 'move_note',
    description: `Move or rename a note to another vault-relative path, and retarget the links other notes hold to it, in one write: [[old/path]] always, [[Old name]] when the file name changes and no other note has that name. Pass exact paths with .md (from search or read_note). Fails, moving nothing, when \`from\` is not a note, \`to\` already exists, or the note changes while moving. Links by a title that differs from the file name are left as they are (they still resolve). A move rewrites the links of at most ${linkingNotes}: \`rewritten\` lists them, \`failed\` names any note that may still link to the old path or name, with the reason, for you to fix with edit_note.`,
    inputSchema: {
      type: 'object',
      properties: {
        from: { type: 'string', description: 'Current path of the note, such as `inbox/plan.md`' },
        to: {
          type: 'string',
          description:
            'New path, such as `projects/acme/plan.md`: relative, ending in .md, no `..`, leading `/`, backslash, drive letter, or hidden (dot) segment',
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

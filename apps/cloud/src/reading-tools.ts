import { READ_MANY_TOKENS, READ_TOKENS, readPart, readingArgs, readingSchema } from './note-reading'
import { followFrom, neighborhood, sameTitle } from './note-links'
import { resolveNote } from './note-writes'
import type { StoredNote } from './store'
import {
  type Tool,
  READS,
  limitArg,
  limitSchema,
  noteSchema,
  requiredArg,
  stringArg,
  stringsArg,
} from './tool'
import { ToolError } from './tool-error'
import { vaultContract } from './vault-contract'

/** Most notes one `read_notes` reads. */
const MAX_NOTES = 20

/** What every reading of a note says first. */
function noteHeader({ path, title, daily, updatedAt, version }: StoredNote): object {
  return { path, title, ...(daily === null ? {} : { daily }), updatedAt, revision: version }
}

/** Whether `name` named the note by its title, which others may have too. */
function isTitleOf({ path, daily }: StoredNote, name: string): boolean {
  return ![path, path.replace(/\.md$/, ''), daily].includes(name.trim())
}

/** The tools that find and read notes. */
export const READING_TOOLS: readonly Tool[] = [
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
      "Read one note's Markdown, with its path, title and revision, and `follow`: up to five linked notes worth reading next, best first, each with why. Follow the ones your task needs; note_neighborhood has the rest. A long note comes a page at a time: with `nextLine`, call again with it as `from_line`, or read its `outline` first and then one `section`. `sameTitle` lists the paths of other notes with this title: check you got the one you meant.",
    inputSchema: {
      type: 'object',
      properties: {
        note: noteSchema,
        ...readingSchema(READ_TOKENS),
        from_line: { type: 'integer', minimum: 1, description: 'The line to start at' },
      },
      required: ['note'],
    },
    annotations: READS,
    run: async (store, args) => {
      const note = await resolveNote(store, requiredArg(args, 'note'))
      const reading = readingArgs(args, READ_TOKENS)
      const isWhole = reading.only === undefined && reading.section === undefined
      return {
        ...noteHeader(note),
        ...readPart(note, reading),
        ...(isWhole && reading.fromLine === 1 ? { follow: await followFrom(store, note) } : {}),
        ...(await sameTitle(store, note)),
      }
    },
  },
  {
    name: 'read_notes',
    description: `Read several notes in one call, up to ${MAX_NOTES}, in the order you name them. One that is not there says so; the rest are still read. Read a cut one on with read_note.`,
    inputSchema: {
      type: 'object',
      properties: {
        notes: {
          type: 'array',
          items: { type: 'string' },
          maxItems: MAX_NOTES,
          description: 'Dates, paths or titles, as `note` in read_note',
        },
        ...readingSchema(READ_MANY_TOKENS),
      },
      required: ['notes'],
    },
    annotations: READS,
    run: async (store, args) => {
      const names = stringsArg(args, 'notes')
      if (names.length === 0 || names.length > MAX_NOTES) {
        throw new ToolError(`\`notes\` must name 1 to ${MAX_NOTES} notes`)
      }
      const reading = readingArgs(args, READ_MANY_TOKENS)
      return {
        notes: await Promise.all(
          names.map(async (name) => {
            try {
              const note = await resolveNote(store, name)
              const others = isTitleOf(note, name) ? await sameTitle(store, note) : {}
              return { ...noteHeader(note), ...readPart(note, reading), ...others }
            } catch (cause) {
              if (cause instanceof ToolError) {
                return { note: name, error: cause.code, message: cause.message }
              }
              throw cause
            }
          }),
        ),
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
]

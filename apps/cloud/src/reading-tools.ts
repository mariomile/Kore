import { z } from 'zod'
import {
  MAX_READ_TOKENS,
  READ_MANY_TOKENS,
  READ_TOKENS,
  partAsked,
  readPart,
  readingArgs,
} from './note-reading'
import { followFrom, neighborhood, sameTitle } from './note-links'
import { resolveNote } from './note-writes'
import { SEARCH_TOOL } from './search-tool'
import type { StoredNote } from './store'
import { type Tool, cloudTool, limitArg, noteArg, optional } from './tool'
import { ToolError } from './tool-error'
import { vaultContract } from './vault-contract'

/** Most notes one `read_notes` reads. */
const MAX_NOTES = 20
const HOW_MANY = `must name 1 to ${MAX_NOTES} notes`

/** What every reading of a note says first. */
function noteHeader({ path, title, daily, updatedAt, version }: StoredNote): object {
  return { path, title, ...(daily === null ? {} : { daily }), updatedAt, revision: version }
}

/** The tools that find and read notes. */
export const READING_TOOLS: readonly Tool[] = [
  cloudTool({
    name: 'vault_guide',
    description:
      "Start here, once per session, before reading or writing: the contract (the user's rules for every agent, such as where notes go and what not to touch), to follow over your own defaults, and a map of the folders.",
    input: {},
    writes: false,
    run: async (store) => {
      const contract = await vaultContract(store)
      return {
        contract: contract === null ? null : { path: contract.path, text: contract.source },
        folders: await store.folders(),
      }
    },
  }),
  SEARCH_TOOL,
  cloudTool({
    name: 'read_note',
    description:
      "One note's Markdown, with `follow`: up to five linked notes worth reading next, best first, and why. A long note comes in pages: pass `nextLine` as `from_line`, or read its outline, then one section. `sameTitle` (other notes with this title) and `alsoAt` (other sections with this heading): check you got the one you meant.",
    input: {
      note: noteArg,
      ...readingArgs(READ_TOKENS),
      from_line: optional(z.int().min(1).describe('The line to start at')),
    },
    writes: false,
    run: async (store, args) => {
      const note = await resolveNote(store, args.note)
      const part = partAsked(args)
      const { from_line: fromLine = 1, max_tokens: maxTokens } = args
      const { fields } = readPart(note, part, fromLine, maxTokens)
      const isStart = part.kind === 'text' && fromLine === 1
      return {
        ...noteHeader(note),
        ...fields,
        ...(isStart ? { follow: await followFrom(store, note) } : {}),
        ...(await sameTitle(store, note)),
      }
    },
  }),
  cloudTool({
    name: 'read_notes',
    description: `Up to ${MAX_NOTES} notes in one call, ${MAX_READ_TOKENS} tokens in all: one cut short or left out has \`nextLine\`, to read on with read_note.`,
    input: {
      notes: z
        .array(z.string())
        .min(1, HOW_MANY)
        .max(MAX_NOTES, HOW_MANY)
        .describe('Dates, paths or titles, as `note` in read_note'),
      ...readingArgs(READ_MANY_TOKENS),
    },
    writes: false,
    run: async (store, args) => {
      const { notes: names, max_tokens: perNote } = args
      const part = partAsked(args)
      const found = await Promise.allSettled(
        names.map(async (name) => {
          const note = await resolveNote(store, name)
          return { note, others: await sameTitle(store, note) }
        }),
      )
      let left = MAX_READ_TOKENS
      const notes = found.map((result, index) => {
        try {
          if (result.status === 'rejected') {
            throw result.reason
          }
          const { note, others } = result.value
          const { fields, tokens } = readPart(note, part, 1, Math.min(perNote, left))
          left -= tokens
          return { ...noteHeader(note), ...fields, ...others }
        } catch (cause) {
          if (cause instanceof ToolError) {
            return { note: names[index], error: cause.code, message: cause.message }
          }
          throw cause
        }
      })
      return { notes }
    },
  }),
  cloudTool({
    name: 'note_neighborhood',
    description:
      'All the notes linked with a note, newest first, when `follow` is not enough: each with the property of the link, such as owner (null: in the text), `out` when this note names it, `in` when it names this one.',
    input: {
      note: noteArg,
      relation: optional(z.string().describe('Only links under this property, e.g. project')),
      limit: limitArg(30, 100),
    },
    writes: false,
    run: async (store, { note: name, relation = null, limit }) => {
      const note = await resolveNote(store, name)
      const { notes, isCut } = await neighborhood(store, note, relation)
      return {
        path: note.path,
        title: note.title,
        truncated: isCut || notes.length > limit,
        notes: notes.slice(0, limit),
      }
    },
  }),
  cloudTool({
    name: 'recent_notes',
    description: 'The most recently updated notes, newest first.',
    input: { limit: limitArg(20, 100) },
    writes: false,
    run: async (store, { limit }) => ({ notes: await store.recent(limit) }),
  }),
]

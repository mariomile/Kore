import {
  type NotePage,
  outlineOf,
  pageOf,
  propertiesOf,
  sectionOf,
} from '@kore/core/markdown/note-page'
import type { StoredNote } from './store'
import { type Args, positiveArg, stringArg } from './tool'
import { ToolError } from './tool-error'

/** How much of a note a tool hands over: all of it by pages, or the part asked for. */

/** Longest text of one note unless asked otherwise, in tokens: read alone, and with others. */
export const READ_TOKENS = 8_000
export const READ_MANY_TOKENS = 2_000

const PARTS = ['properties', 'outline'] as const

/** What of a note to read, and at most how much. */
export interface Reading {
  /** Only the frontmatter, or only the headings; undefined for the text. */
  readonly only: (typeof PARTS)[number] | undefined
  readonly section: string | undefined
  readonly fromLine: number
  readonly maxTokens: number
}

/** The arguments a reading takes, for a tool that gives `maxTokens` per note unless asked. */
export function readingSchema(maxTokens: number) {
  return {
    only: {
      type: 'string',
      enum: PARTS,
      description: 'properties: the frontmatter alone. outline: the headings, each after its line',
    },
    section: { type: 'string', description: 'Only the section under this heading' },
    max_tokens: {
      type: 'integer',
      minimum: 1,
      description: `Longest text per note (default ${maxTokens}); a cut one has nextLine`,
    },
  }
}

export function readingArgs(args: Args, maxTokens: number): Reading {
  const only = stringArg(args, 'only')
  const part = PARTS.find((name) => name === only)
  if (only !== undefined && part === undefined) {
    throw new ToolError(`\`only\` must be ${PARTS.join(' or ')}`)
  }
  return {
    only: part,
    section: stringArg(args, 'section'),
    fromLine: positiveArg(args, 'from_line') ?? 1,
    maxTokens: positiveArg(args, 'max_tokens') ?? maxTokens,
  }
}

function paged({ text, nextLine }: NotePage): object {
  return { content: text, ...(nextLine === null ? {} : { nextLine }) }
}

/** The text of `note` that `reading` asks for, as a tool answers it. */
export function readPart(note: StoredNote, reading: Reading): object {
  const { only, section, fromLine, maxTokens } = reading
  if (only === 'properties') {
    return { properties: propertiesOf(note.source) }
  }
  if (only === 'outline') {
    return { outline: outlineOf(note.source) }
  }
  if (section === undefined) {
    return paged(pageOf({ text: note.source, line: 1 }, fromLine, maxTokens))
  }
  const lines = sectionOf(note.source, section)
  if (lines === null) {
    throw new ToolError(
      `${note.path} has no section "${section}". \`only: "outline"\` lists its headings.`,
      'NOT_FOUND',
      { path: note.path },
    )
  }
  return paged(pageOf(lines, fromLine, maxTokens))
}

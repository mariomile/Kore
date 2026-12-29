import {
  outlineOf,
  pageOf,
  propertiesOf,
  sectionOf,
  tokensOf,
  wholeNote,
} from '@kore/core/markdown/note-page'
import { z } from 'zod'
import type { StoredNote } from './store'
import { cappedArg, optional } from './tool'
import { ToolError } from './tool-error'

/** How much of a note a tool hands over: all of it by pages, or the part asked for. */

/** Longest text of one note unless asked otherwise, in tokens: read alone, and with others. */
export const READ_TOKENS = 8_000
export const READ_MANY_TOKENS = 2_000

/** Longest text of one answer, whatever is asked: a client drops one that is much longer. */
export const MAX_READ_TOKENS = 20_000

const ONLY = ['properties', 'outline'] as const

/** What of a note to read: its frontmatter, its headings, one section of it, or all its text. */
export type NotePart =
  | { readonly kind: (typeof ONLY)[number] }
  | { readonly kind: 'section'; readonly heading: string }
  | { readonly kind: 'text' }

/** The arguments that say what to read, of a tool that gives `maxTokens` per note unless asked. */
export function readingArgs(maxTokens: number) {
  return {
    only: optional(
      z
        .enum(ONLY)
        .describe('properties: the frontmatter alone. outline: the headings, each after its line'),
    ),
    section: optional(z.string().describe('Only the section under this heading')),
    max_tokens: cappedArg(
      maxTokens,
      MAX_READ_TOKENS,
      `Longest text per note (default ${maxTokens}); a cut one has nextLine`,
    ),
  }
}

/** The part of a note that `only` and `section` ask for. */
export function partAsked({
  only,
  section,
}: {
  readonly only?: (typeof ONLY)[number] | undefined
  readonly section?: string | undefined
}): NotePart {
  if (only !== undefined && section !== undefined) {
    throw new ToolError('Pass `only` or `section`, not both')
  }
  return section === undefined ? { kind: only ?? 'text' } : { kind: 'section', heading: section }
}

/** What a tool answers with of a part, and how many tokens of it that hands over. */
interface PartRead {
  readonly fields: object
  readonly tokens: number
}

/** The `part` of `note` from line `fromLine` that fits in `maxTokens`; none of it when that is 0. */
export function readPart(
  { path, source }: StoredNote,
  part: NotePart,
  fromLine: number,
  maxTokens: number,
): PartRead {
  if (part.kind === 'properties' || part.kind === 'outline') {
    const whole = part.kind === 'outline' ? outlineOf(source) : propertiesOf(source)
    const { text } = pageOf({ text: whole, line: 1 }, 1, maxTokens)
    const omitted = whole.length - text.length
    return {
      fields: { [part.kind]: text, ...(omitted === 0 ? {} : { omitted }) },
      tokens: tokensOf(text),
    }
  }
  const lines = part.kind === 'section' ? sectionOf(source, part.heading) : wholeNote(source)
  if (lines === null) {
    throw new ToolError(
      `${path} has no such section. \`only: "outline"\` lists its headings.`,
      'NOT_FOUND',
      { path },
    )
  }
  const { text, nextLine, omitted } = pageOf(lines, fromLine, maxTokens)
  return {
    fields: {
      content: text,
      ...(nextLine === null ? {} : { nextLine }),
      ...(omitted === 0 ? {} : { omitted }),
      ...(lines.alsoAt.length === 0 ? {} : { alsoAt: lines.alsoAt }),
    },
    tokens: tokensOf(text),
  }
}

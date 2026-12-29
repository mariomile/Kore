import type { AgentTool, ToolDefinition } from '@kore/core/agent-tools/define-tool'
import { defineTool } from '@kore/core/agent-tools/define-tool'
import { z } from 'zod'
import type { ToolCaller } from './caller'
import { isNoteFolder } from './note'
import type { NoteStore } from './store'

/** What a tool of the Worker is, and the arguments several of them take. */

/** The arguments of a call as they came in. */
export type Args = Readonly<Record<string, unknown>>

export type Tool = AgentTool<NoteStore, ToolCaller>

/** {@link defineTool} for a tool over the notes in Kore Cloud. */
export function cloudTool<Shape extends z.ZodRawShape>(
  tool: ToolDefinition<NoteStore, ToolCaller, Shape>,
): Tool {
  return defineTool(tool)
}

/** An argument that may be left out, or sent as `null`: some clients name every argument there is. */
export function optional<Schema extends z.ZodType>(
  schema: Schema,
): z.ZodPreprocess<z.ZodOptional<Schema>> {
  return z.preprocess((value) => value ?? undefined, schema.optional())
}

/** Text that says something. */
export const filled = z.string().refine((text) => text.trim() !== '', 'is empty')

export const noteArg = filled.describe('A date (YYYY-MM-DD), path or title')

/** Every note-write tool takes it; see {@link ToolCaller.why}. */
export const whyArg = optional(
  z.string().describe('One short sentence for the user, in their language'),
)

/** What the note tools that change an existing note take; see `requireRevision`. */
export const expectedRevisionArg = optional(
  z.int().min(1).describe('The `revision` you read; refused if it changed'),
)

/** How many of something to answer with: `fallback` unless asked, and `max` when asked for more. */
export function limitArg(fallback: number, max: number, description = `Default ${fallback}`) {
  return optional(z.int().min(1).describe(description)).transform((limit) =>
    Math.min(limit ?? fallback, max),
  )
}

/** {@link limitArg} whose schema names the `max`, for one an agent may want to reach. */
export function cappedArg(fallback: number, max: number, description = `Default ${fallback}`) {
  const count = z.int().min(1).meta({ maximum: max, description })
  return optional(count).transform((limit) => Math.min(limit ?? fallback, max))
}

/** A list of texts, empty when left out. */
export function listArg(description: string) {
  return optional(z.array(z.string()).describe(description)).transform((list) => list ?? [])
}

/** A key made up by the client; see `receipts.ts`. */
export function keyArg(maxLength: number) {
  return filled.refine(
    ({ length }) => length <= maxLength,
    `must have at most ${maxLength} characters`,
  )
}

/** A path in the vault without the slashes around it; empty for the vault itself. */
export const placeArg = z.string().transform((path) =>
  path
    .normalize('NFC')
    .trim()
    .replaceAll(/^\/+|\/+$/g, ''),
)

/** Why {@link isNoteFolder} refused a folder. */
export const NOT_A_FOLDER = 'is not a folder of the vault, such as "projects/acme"'

/** A folder of the vault. */
export const folderArg = placeArg.refine(isNoteFolder, NOT_A_FOLDER)

import type { ToolInputSchema } from '@kore/core/tasks/task-tools'
import type { Caller } from './caller'
import type { NoteTarget } from './note-writes'
import type { NoteStore } from './store'
import { ToolError } from './tool-error'

/** What a tool is, and how each one describes and reads its arguments. */

export type Args = Record<string, unknown>

export interface Tool {
  name: string
  description: string
  /** Its arguments, as JSON Schema. */
  inputSchema: ToolInputSchema
  annotations: { readOnlyHint: boolean; destructiveHint: false; idempotentHint: boolean }
  run: (store: NoteStore, args: Args, caller: Caller) => Promise<unknown>
}

export const noteSchema = {
  type: 'string',
  description: 'A YYYY-MM-DD date, vault-relative path, or note title',
}
/** Every note-write tool takes it; see {@link Caller.why}. */
export const whySchema = {
  type: 'string',
  description:
    "Why you make this change, in one short sentence in the user's language; Kore shows it",
}
/** What the note tools that change an existing note take; see {@link requireRevision}. */
export const expectedRevisionSchema = {
  type: 'integer',
  minimum: 1,
  description: 'The `revision` you read: refused when the note changed since',
}

export function limitSchema(fallback: number) {
  return {
    type: 'integer',
    minimum: 1,
    description: `Maximum results (default ${fallback})`,
  }
}

export function stringArg(args: Args, key: string): string | undefined {
  const value = args[key]
  if (value === undefined || value === null) {
    return undefined
  }
  if (typeof value !== 'string') {
    throw new ToolError(`\`${key}\` must be a string`)
  }
  return value
}

export function requiredArg(args: Args, key: string): string {
  const value = stringArg(args, key)
  if (value === undefined || value.trim() === '') {
    throw new ToolError(`\`${key}\` is required`)
  }
  return value
}

/** The note a write is for, and the revision the caller read it at. */
export function noteTarget(args: Args): NoteTarget {
  return { note: requiredArg(args, 'note'), expectedRevision: expectedRevision(args) }
}

export function expectedRevision(args: Args): number | undefined {
  const value = args.expected_revision
  if (value === undefined || value === null) {
    return undefined
  }
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 1) {
    throw new ToolError('`expected_revision` must be the whole number read_note gave as `revision`')
  }
  return value
}

export function positiveArg(args: Args, key: string): number | undefined {
  const value = args[key]
  if (value === undefined || value === null) {
    return undefined
  }
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 1) {
    throw new ToolError(`\`${key}\` must be a positive integer`)
  }
  return value
}

export function limitArg(args: Args, fallback: number, max: number): number {
  return Math.min(positiveArg(args, 'limit') ?? fallback, max)
}

export function recordArg(args: Args, key: string): Record<string, unknown> {
  const value = args[key]
  if (value === undefined || value === null) {
    return {}
  }
  if (typeof value !== 'object' || Array.isArray(value)) {
    throw new ToolError(`\`${key}\` must be an object`)
  }
  return value as Record<string, unknown>
}

export function stringsArg(args: Args, key: string): string[] {
  const value = args[key]
  if (value === undefined || value === null) {
    return []
  }
  if (!Array.isArray(value) || value.some((item) => typeof item !== 'string')) {
    throw new ToolError(`\`${key}\` must be a list of strings`)
  }
  return value as string[]
}

/** The annotations of a tool that reads, and of one that writes. */
export const READS = { readOnlyHint: true, destructiveHint: false, idempotentHint: true } as const
export const WRITES = {
  readOnlyHint: false,
  destructiveHint: false,
  idempotentHint: false,
} as const

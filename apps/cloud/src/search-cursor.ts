import { z } from 'zod'
import { hex } from './hex'
import type { SearchRequest } from './note-finder'
import { digest } from './secrets'
import { ToolError } from './tool-error'

/** Where a page of a search starts. */
export interface Position {
  /** The list the search is at. */
  readonly step: number
  /** How many notes of that list came before. */
  readonly offset: number
  /** How many notes before hold every word. */
  readonly full: number
}

export const START: Position = { step: 0, offset: 0, full: 0 }

/** What a cursor is good for: one question, asked of the same notes. */
export interface CursorScope {
  readonly question: string
  /** The number of the vault's last write. */
  readonly lastWrite: number
}

const count = z
  .string()
  .regex(/^\d{1,15}$/)
  .transform(Number)

const cursorSchema = z
  .string()
  .transform((cursor) => cursor.split('.'))
  .pipe(z.tuple([count, count, count, count, z.string()]))

/** `request` in a few letters. */
export async function questionOf(request: SearchRequest): Promise<string> {
  return hex(await digest(JSON.stringify(request))).slice(0, 8)
}

export function writeCursor(
  { step, offset, full }: Position,
  { lastWrite, question }: CursorScope,
): string {
  return [step, offset, full, lastWrite, question].join('.')
}

/** Where `cursor` points; refused when it is not one of `scope`. */
export function readCursor(cursor: string, scope: CursorScope): Position {
  const { data } = cursorSchema.safeParse(cursor)
  if (data === undefined) {
    throw new ToolError('`cursor` is not one a search gave: pass its `nextCursor` as it is')
  }
  const [step, offset, full, lastWrite, question] = data
  if (question !== scope.question) {
    throw new ToolError('`cursor` is of another search: pass it with the same arguments')
  }
  if (lastWrite !== scope.lastWrite) {
    throw new ToolError(
      'The vault changed since the last page, so the next could repeat or miss notes. Search again without `cursor`; a higher `limit` or a closer filter saves pages.',
      'STALE_CURSOR',
    )
  }
  return { step, offset, full }
}

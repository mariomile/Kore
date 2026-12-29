import type { PropertyTest } from '@kore/core/tags/property-test'
import { isCalendarDate } from '@kore/utils'
import { z } from 'zod'
import type { TypeDefinitions } from '@kore/core/tags/type-contract'
import { isNoteFolder } from './note'
import type { DayRange, SearchRequest } from './note-finder'
import { searchNotes } from './note-search'
import { NOT_A_FOLDER, cloudTool, filled, optional, placeArg } from './tool'
import { requireType } from './vault-types'

/** The tool that finds notes. */

const DEFAULT_RESULTS = 10
const MAX_RESULTS = 50

/** The most folders, tags or types one search names. */
const MAX_NAMES = 10

const day = optional(
  z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'is not a date (YYYY-MM-DD)')
    .refine(isCalendarDate, 'is no day of the calendar'),
)
const days = z
  .strictObject({ from: day, to: day })
  .refine(
    ({ from, to }) => from === undefined || to === undefined || from <= to,
    '`from` is after `to`',
  )
const scalar = z.union([z.string(), z.number(), z.boolean()])
const bound = optional(scalar)
const propertyArg = z.union([
  scalar,
  z.array(scalar).min(1).max(MAX_NAMES),
  z.strictObject({ from: bound, to: bound }),
])

function namesArg(description: string) {
  return optional(z.array(filled.trim()).max(MAX_NAMES).describe(description))
}

/** A folder, or the path of a note. */
const place = placeArg.refine((path) => isNoteFolder(path.replace(/\.md$/, '')), NOT_A_FOLDER)

function placesArg(description: string) {
  return optional(z.array(place).max(MAX_NAMES).describe(description))
}

function range(between: z.infer<typeof days> | undefined): DayRange {
  return { from: between?.from ?? null, to: between?.to ?? null }
}

function dailyOf(value: z.infer<typeof days> | boolean | undefined): SearchRequest['daily'] {
  if (typeof value === 'object') {
    return range(value)
  }
  return value === undefined ? 'any' : value ? range(undefined) : 'none'
}

function propertyTest(value: z.infer<typeof propertyArg>): PropertyTest {
  if (typeof value !== 'object') {
    return { kind: 'any', values: [value] }
  }
  return Array.isArray(value)
    ? { kind: 'any', values: value }
    : { kind: 'range', from: value.from ?? null, to: value.to ?? null }
}

export const SEARCH_TOOL = cloudTool({
  name: 'search',
  description:
    'Find notes by their words, not by meaning: when nothing fits, try other words or the other language. A note must hold every word (title counts most, then tags); `"quoted words"` stand in that order, `-word` leaves notes out. When few hold them all, some `partial` ones follow. Filters alone list notes, newest first. `section`: where the passage is in a long note, for read_note. The run log, the memory inbox and templates are left out unless `in` names them.',
  input: {
    query: optional(z.string().describe('A few words, or an exact title or path')),
    in: placesArg('Only in these folders'),
    not_in: placesArg('Not in these, such as raw sources'),
    types: namesArg('Of any of these types (list_types)'),
    tags: namesArg('With all these tags, or tags under them'),
    any_tag: namesArg('With any of these tags'),
    properties: optional(
      z.record(z.string(), propertyArg).meta({
        // The example says it in fewer characters than the schema of a value.
        additionalProperties: true,
        description:
          'Whose properties hold a value, one of a list, or a range: {"status": ["open", "paused"], "due": {"from": "2026-01-01"}}',
      }),
    ),
    updated: optional(days.describe('Last change between two days, YYYY-MM-DD')),
    daily: optional(
      z
        .union([z.boolean(), days])
        .describe('true: only daily notes; false: none; or those between two days'),
    ),
    limit: optional(z.int().min(1).max(MAX_RESULTS).describe(`Default ${DEFAULT_RESULTS}`)),
    cursor: optional(
      z
        .string()
        .describe('`nextCursor` of the page before; a page may hold few notes and still have one'),
    ),
  },
  writes: false,
  run: async (store, args) => {
    const typeNames = args.types ?? []
    const types: TypeDefinitions = typeNames.length === 0 ? new Map() : await store.tags.types()
    const request: SearchRequest = {
      query: args.query?.trim() ?? '',
      in: args.in ?? [],
      notIn: args.not_in ?? [],
      types: typeNames.map((name) => requireType(types, name).key),
      tags: [...(args.tags ?? []).map((tag) => [tag]), args.any_tag ?? []],
      properties: Object.entries(args.properties ?? {}).map(([key, value]) => ({
        key,
        test: propertyTest(value),
      })),
      daily: dailyOf(args.daily),
      updated: range(args.updated),
    }
    return await searchNotes(
      store,
      types,
      request,
      args.limit ?? DEFAULT_RESULTS,
      args.cursor ?? null,
    )
  },
})

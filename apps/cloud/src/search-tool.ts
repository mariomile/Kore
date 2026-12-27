import type { PropertyTest } from '@kore/core/tags/property-test'
import { isCalendarDate } from '@kore/utils'
import { z } from 'zod'
import type { TypeDefinitions } from '@kore/core/tags/type-contract'
import { isNoteFolder } from './note'
import type { DayRange, SearchRequest } from './note-finder'
import { searchNotes } from './note-search'
import { READS, type Tool } from './tool'
import { ToolError } from './tool-error'
import { requireType } from './vault-types'

/** The tool that finds notes. */

const DEFAULT_RESULTS = 10
const MAX_RESULTS = 50

/** The most folders, tags or types one search names. */
const MAX_NAMES = 10

const day = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}$/)
  .refine(isCalendarDate, 'is no day of the calendar')
const days = z
  .strictObject({ from: day.nullish(), to: day.nullish() })
  .refine(({ from, to }) => !from || !to || from <= to, '`from` is after `to`')
const names = z.array(z.string().trim().min(1)).max(MAX_NAMES)
const scalar = z.union([z.string(), z.number(), z.boolean()])

/** A folder, or the path of a note, without the slashes around it. */
const place = z
  .string()
  .transform((path) =>
    path
      .normalize('NFC')
      .trim()
      .replaceAll(/^\/+|\/+$/g, ''),
  )
  .refine((path) => isNoteFolder(path.replace(/\.md$/, '')), 'is not a folder of the vault')
const places = z.array(place).max(MAX_NAMES)

const searchArgs = z.strictObject({
  query: z.string().nullish(),
  in: places.nullish(),
  not_in: places.nullish(),
  types: names.nullish(),
  tags: names.nullish(),
  any_tag: names.nullish(),
  properties: z
    .record(
      z.string(),
      z.union([
        scalar,
        z.array(scalar).min(1).max(MAX_NAMES),
        z.strictObject({ from: scalar.nullish(), to: scalar.nullish() }),
      ]),
    )
    .nullish(),
  updated: days.nullish(),
  daily: z.union([z.boolean(), days]).nullish(),
  limit: z.int().min(1).max(MAX_RESULTS).nullish(),
  cursor: z.string().nullish(),
})

function range(value: z.infer<typeof days> | null | undefined): DayRange {
  return { from: value?.from ?? null, to: value?.to ?? null }
}

function dailyOf(value: z.infer<typeof searchArgs>['daily']): SearchRequest['daily'] {
  if (typeof value === 'object') {
    return value === null ? 'any' : range(value)
  }
  return value === undefined ? 'any' : value ? range(null) : 'none'
}

type PropertyArg = NonNullable<z.infer<typeof searchArgs>['properties']>[string]

function propertyTest(value: PropertyArg): PropertyTest {
  if (typeof value !== 'object') {
    return { kind: 'any', values: [value] }
  }
  return Array.isArray(value)
    ? { kind: 'any', values: value }
    : { kind: 'range', from: value.from ?? null, to: value.to ?? null }
}

/** JSON Schema of a list of names. */
function listSchema(description: string): Record<string, unknown> {
  return { type: 'array', items: { type: 'string' }, maxItems: MAX_NAMES, description }
}

const dayProperties = { from: { type: 'string' }, to: { type: 'string' } }

export const SEARCH_TOOL: Tool = {
  name: 'search',
  description:
    'Find notes by their words, not by meaning: try other words, or the other language, when nothing fits. A note must hold every word (title counts most, then tags); `"quoted words"` stand in that order and `-word` leaves notes out. When few hold them all, notes with some follow, marked `partial`. The filters narrow it, and alone they list notes, newest first. `section` is where the passage is in a long note: read_note takes it. The run log, the memory inbox and templates are left out unless `in` names them.',
  inputSchema: {
    type: 'object',
    properties: {
      query: { type: 'string', description: 'A few words, or an exact title or path' },
      in: listSchema('Only in these folders'),
      not_in: listSchema('Not in these folders, such as raw sources'),
      types: listSchema('Only notes of any of these types (list_types)'),
      tags: listSchema('Only notes with all these tags, or tags under them'),
      any_tag: listSchema('Only notes with any of these tags'),
      properties: {
        type: 'object',
        additionalProperties: true,
        description:
          'Only notes whose properties hold a value, one of a list, or a range: {"status": ["open", "paused"], "due": {"from": "2026-01-01"}}',
      },
      updated: {
        type: 'object',
        properties: dayProperties,
        description: 'Last change between two days, YYYY-MM-DD',
      },
      daily: {
        type: ['boolean', 'object'],
        properties: dayProperties,
        description: 'true: only daily notes; false: none; or those between two days',
      },
      limit: {
        type: 'integer',
        minimum: 1,
        maximum: MAX_RESULTS,
        description: `Default ${DEFAULT_RESULTS}`,
      },
      cursor: {
        type: 'string',
        description:
          '`nextCursor` of the page before; a page may hold few notes and still have one',
      },
    },
  },
  annotations: READS,
  run: async (store, args) => {
    const { success, data, error } = searchArgs.safeParse(args)
    if (!success) {
      throw new ToolError(`The search is not valid:\n${z.prettifyError(error)}`)
    }
    const typeNames = data.types ?? []
    const types: TypeDefinitions = typeNames.length === 0 ? new Map() : await store.tags.types()
    const request: SearchRequest = {
      query: data.query?.trim() ?? '',
      in: data.in ?? [],
      notIn: data.not_in ?? [],
      types: typeNames.map((name) => requireType(types, name).key),
      tags: [...(data.tags ?? []).map((tag) => [tag]), data.any_tag ?? []],
      properties: Object.entries(data.properties ?? {}).map(([key, value]) => ({
        key,
        test: propertyTest(value),
      })),
      daily: dailyOf(data.daily),
      updated: range(data.updated),
    }
    return await searchNotes(
      store,
      types,
      request,
      data.limit ?? DEFAULT_RESULTS,
      data.cursor ?? null,
    )
  },
}

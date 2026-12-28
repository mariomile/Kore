import { z } from 'zod'
import type { FetchFn } from '../sync/github-api'
import { parseFrontmatter, splitFrontmatter, upsertFrontmatter } from '../markdown/frontmatter'
import { TAG_DEFINITION_MARKER } from '../tags/tag-type'
import { getJson, HttpStatusError, sleep } from './http'
import { headingText, noteWithFrontmatter } from './markdown'
import {
  defaultNoteShape,
  shapeHasSection,
  shapeNoteBody,
  shapeNoteProperties,
  shapeTypeColumns,
  type NoteShape,
  type NoteShapeSpec,
} from './note-shape'
import type { Connector, ConnectorFetchInput, ConnectorNote } from './types'

/**
 * Granola meeting notes through Granola's public API (personal API key,
 * created in the Granola desktop app under Connect → Personal API keys, where
 * its scopes can also be changed later), one note per meeting holding
 * Granola's AI summary. The API lists only notes whose summary is ready, so a
 * meeting lands once it is complete and is never rewritten afterwards: what
 * the user adds to the note in Kore stays theirs.
 *
 * Where notes land is the user's path pattern (`{date} {title}` by default,
 * with `{month}` and `{year}` for folders). The id key, `granola_id`, is the
 * one other Granola syncs (the `granola-sync` Obsidian plugin) write, so a
 * meeting already in the vault is recognized wherever it sits, under the
 * API's note id or the meeting's document UUID.
 *
 * API reference: https://docs.granola.ai/introduction
 */

const API_BASE = 'https://public-api.granola.ai/v1'

/** The Granola type's tag, on Kore Cloud: every meeting note carries it first. */
export const GRANOLA_TYPE_TAG = 'Granola'

/**
 * What a meeting note offers to shape: its properties, in the order the
 * connector always wrote them, and its body sections. The defaults are the
 * notes it wrote before there was a choice (summary only).
 */
export const GRANOLA_NOTE_SHAPE: NoteShapeSpec = {
  idKey: 'granola_id',
  properties: [
    { key: 'date', label: 'Date' },
    { key: 'time', label: 'Time' },
    { key: 'attendees', label: 'Attendees' },
    { key: 'granola_folders', label: 'Granola folders' },
    { key: 'granola_url', label: 'Granola link' },
  ],
  sections: [
    { id: 'summary', label: 'Summary', on: true },
    { id: 'my_notes', label: 'My notes', on: false },
    { id: 'transcript', label: 'Transcript', on: false },
  ],
}

const DEFAULT_SHAPE = defaultNoteShape(GRANOLA_NOTE_SHAPE)

/** The API's page-size ceiling. */
const PAGE_SIZE = 30

/** Spacing between requests, under the API's 5 requests/second sustained rate. */
const REQUEST_SPACING_MS = 250

const listPageSchema = z.object({
  notes: z.array(z.object({ id: z.string() })),
  hasMore: z.boolean().nullish(),
  cursor: z.string().nullish(),
})

const personSchema = z.object({
  name: z.string().nullish(),
  email: z.string().nullish(),
})

const transcriptLineSchema = z.object({
  speaker: z
    .object({
      source: z.string().nullish(),
      attribution: z.string().nullish(),
      name: z.string().nullish(),
    })
    .nullish(),
  text: z.string(),
  start_time: z.string().nullish(),
})

const noteSchema = z.object({
  id: z.string(),
  title: z.string().nullish(),
  created_at: z.string(),
  web_url: z.string().nullish(),
  calendar_event: z.object({ scheduled_start_time: z.string().nullish() }).nullish(),
  attendees: z.array(personSchema).nullish(),
  folder_membership: z.array(z.object({ name: z.string() })).nullish(),
  summary_markdown: z.string().nullish(),
  summary_text: z.string().nullish(),
  private_notes_markdown: z.string().nullish(),
  private_notes_text: z.string().nullish(),
  transcript: z.array(transcriptLineSchema).nullish(),
})

const transcriptSchema = z.union([
  z.array(transcriptLineSchema),
  z.object({ transcript: z.array(transcriptLineSchema).nullish() }),
])

/** One Granola meeting note as the API returns it. */
export type GranolaNote = z.infer<typeof noteSchema>

function authHeaders(token: string): Record<string, string> {
  return { Authorization: `Bearer ${token}` }
}

/**
 * The local date (`YYYY-MM-DD`) and `HH:MM` of `iso` in `timeZone` (the
 * runtime's own when omitted), or `null` for a bad timestamp.
 */
function localMoment(iso: string, timeZone?: string): { date: string; time: string } | null {
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) {
    return null
  }
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat('en-CA', {
      timeZone,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      hourCycle: 'h23',
    })
      .formatToParts(date)
      .map((part) => [part.type, part.value]),
  )
  return {
    date: `${parts.year}-${parts.month}-${parts.day}`,
    time: `${parts.hour}:${parts.minute}`,
  }
}

/** When the meeting was: the calendar start, else when the note was made. */
function meetingStart(note: GranolaNote): string {
  return note.calendar_event?.scheduled_start_time ?? note.created_at
}

function folderNames(note: GranolaNote): string[] {
  return Array.from(
    new Set((note.folder_membership ?? []).map((folder) => folder.name.trim())),
  ).filter((name) => name !== '')
}

function speakerLabel(line: z.infer<typeof transcriptLineSchema>): string {
  const name = line.speaker?.name?.trim()
  if (name) {
    return name
  }
  if (line.speaker?.attribution === 'me' || line.speaker?.source === 'microphone') {
    return 'Me'
  }
  return 'Them'
}

/** The transcript as paragraphs, one per speaker turn; `null` when empty. */
export function renderGranolaTranscript(
  lines: readonly z.infer<typeof transcriptLineSchema>[],
): string | null {
  const turns: { speaker: string; text: string[] }[] = []
  for (const line of lines) {
    const text = line.text.trim()
    if (text === '') {
      continue
    }
    const speaker = speakerLabel(line)
    const last = turns.at(-1)
    if (last?.speaker === speaker) {
      last.text.push(text)
    } else {
      turns.push({ speaker, text: [text] })
    }
  }
  if (turns.length === 0) {
    return null
  }
  return turns.map((turn) => `**${turn.speaker}:** ${turn.text.join(' ')}`).join('\n\n')
}

function attendeeNames(note: GranolaNote): string[] {
  const names = (note.attendees ?? []).flatMap((person) => {
    const name = person.name?.trim() || person.email?.trim()
    return name ? [name] : []
  })
  return Array.from(new Set(names))
}

/** The summary body, or `null` while Granola has none for this meeting. */
function summaryBody(note: GranolaNote): string | null {
  const summary = (note.summary_markdown ?? note.summary_text ?? '').trim()
  return summary === '' ? null : summary
}

/** How a meeting note is written: the user's shape, and the zone its date and time are in. */
export interface GranolaLook {
  readonly shape?: NoteShape
  /** IANA zone (`Europe/Rome`); omitted: the runtime's own. */
  readonly timeZone?: string
}

/**
 * The full markdown for a meeting note; `null` when it has no summary yet.
 * `tags` lead its tag list (the type's tag first where the settings have
 * one); the title is always its H1, the sections follow in the user's order.
 */
export function renderGranolaNote(
  note: GranolaNote,
  tags: readonly string[],
  look: GranolaLook = {},
): string | null {
  const summary = summaryBody(note)
  if (summary === null) {
    return null
  }
  const shape = look.shape ?? DEFAULT_SHAPE
  const title = headingText(note.title ?? '') || 'Untitled meeting'
  const moment = localMoment(meetingStart(note), look.timeZone)
  const privateNotes = (note.private_notes_markdown ?? note.private_notes_text ?? '').trim()
  const transcript = shapeHasSection(shape, 'transcript')
    ? renderGranolaTranscript(note.transcript ?? [])
    : null
  const body = shapeNoteBody(shape, {
    summary,
    my_notes: privateNotes === '' ? undefined : `## My notes\n\n${privateNotes}`,
    transcript: transcript === null ? undefined : `## Transcript\n\n${transcript}`,
  })
  return noteWithFrontmatter(
    {
      title,
      granola_id: note.id,
      ...shapeNoteProperties(GRANOLA_NOTE_SHAPE, shape, {
        date: moment?.date,
        time: moment?.time,
        attendees: attendeeNames(note),
        granola_folders: folderNames(note),
        granola_url: note.web_url ?? undefined,
      }),
      tags: [...tags],
    },
    `${[`# ${title}`, body].filter((part) => part !== '').join('\n\n')}\n`,
  )
}

/**
 * The meeting's document UUID, from its web URL (`…/d/<uuid>`): the id that
 * notes written through Granola's app side (the `granola-sync` Obsidian
 * plugin, agents using Granola's MCP) carry as `granola_id`, where the
 * public API's own id is a `not_…` one.
 */
function documentId(note: GranolaNote): string | null {
  return /\/d\/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})/i.exec(note.web_url ?? '')?.[1] ?? null
}

function meetingNote(
  note: GranolaNote,
  tags: readonly string[],
  look: GranolaLook,
): ConnectorNote | null {
  const source = renderGranolaNote(note, tags, look)
  if (source === null) {
    return null
  }
  const moment = localMoment(meetingStart(note), look.timeZone)
  const date = moment?.date ?? null
  const title = headingText(note.title ?? '') || 'Untitled meeting'
  const alias = documentId(note)
  return {
    sourceId: note.id,
    ...(alias === null ? {} : { aliases: [alias] }),
    title,
    fields: {
      title,
      date: date ?? '',
      time: moment?.time.replace(':', '.') ?? '',
      month: date?.slice(0, 7) ?? '',
      year: date?.slice(0, 4) ?? '',
      folder: folderNames(note)[0] ?? '',
    },
    ...(moment === null ? {} : { day: { date: moment.date, time: moment.time } }),
    source,
    merge: () => null,
  }
}

async function verify(token: string, fetchFn: FetchFn): Promise<void> {
  await getJson(
    fetchFn,
    `${API_BASE}/notes?page_size=1`,
    authHeaders(token),
    listPageSchema,
    'Granola',
  )
}

/**
 * One meeting's detail, with its transcript when asked. A transcript too
 * large to inline (HTTP 413) comes from its own endpoint instead.
 */
async function fetchNote(
  input: { readonly fetchFn: FetchFn; readonly token: string },
  id: string,
  withTranscript: boolean,
): Promise<GranolaNote> {
  const url = `${API_BASE}/notes/${encodeURIComponent(id)}`
  const headers = authHeaders(input.token)
  if (!withTranscript) {
    return await getJson(input.fetchFn, url, headers, noteSchema, 'Granola note')
  }
  try {
    return await getJson(
      input.fetchFn,
      `${url}?include=transcript`,
      headers,
      noteSchema,
      'Granola note',
    )
  } catch (cause) {
    if (!(cause instanceof HttpStatusError) || cause.status !== 413) {
      throw cause
    }
  }
  const note = await getJson(input.fetchFn, url, headers, noteSchema, 'Granola note')
  await sleep(REQUEST_SPACING_MS)
  const transcript = await getJson(
    input.fetchFn,
    `${url}/transcript`,
    headers,
    transcriptSchema,
    'Granola transcript',
  )
  return { ...note, transcript: Array.isArray(transcript) ? transcript : transcript.transcript }
}

/**
 * A listed meeting's detail, or `null` when Granola no longer serves it
 * (404: deleted, unshared, or its summary withdrawn since the list was
 * read). One such meeting is skipped, never allowed to fail the whole run:
 * the run would stop on it every time and no later meeting would land.
 */
async function fetchListedNote(
  input: { readonly fetchFn: FetchFn; readonly token: string },
  id: string,
  withTranscript: boolean,
): Promise<GranolaNote | null> {
  try {
    return await fetchNote(input, id, withTranscript)
  } catch (cause) {
    if (cause instanceof HttpStatusError && cause.status === 404) {
      return null
    }
    throw cause
  }
}

/** Whether a file is the transcript the `granola-sync` plugin keeps beside a meeting's note, under the same id. */
export function isGranolaTranscript(source: string): boolean {
  return parseFrontmatter(splitFrontmatter(source).raw).data.type === 'transcript'
}

/** One page of the meeting list: the ids on it, and the cursor of the next (`null`: the last). */
export interface GranolaPage {
  readonly ids: readonly string[]
  readonly next: string | null
}

/**
 * One page of the meetings created after `since` (all when `null`), from
 * `cursor`. The app's sync walks every page in one go; Kore Cloud reads a
 * page per run, so a large first import spreads over runs.
 */
export async function fetchGranolaPage(input: {
  readonly fetchFn: FetchFn
  readonly token: string
  readonly since: Date | null
  readonly cursor: string | null
}): Promise<GranolaPage> {
  const params = new URLSearchParams({ page_size: String(PAGE_SIZE) })
  if (input.since !== null) {
    params.set('created_after', input.since.toISOString())
  }
  if (input.cursor !== null) {
    params.set('cursor', input.cursor)
  }
  const page = await getJson(
    input.fetchFn,
    `${API_BASE}/notes?${params.toString()}`,
    authHeaders(input.token),
    listPageSchema,
    'Granola notes',
  )
  return {
    ids: page.notes.map((listed) => listed.id),
    next: page.hasMore === true && page.cursor ? page.cursor : null,
  }
}

/**
 * A listed meeting's note, or `null` when Granola no longer serves it or
 * has no summary for it yet. Requests are spaced under the API's rate.
 */
export async function fetchGranolaMeeting(
  input: { readonly fetchFn: FetchFn; readonly token: string },
  id: string,
  tags: readonly string[],
  look: GranolaLook = {},
): Promise<ConnectorNote | null> {
  await sleep(REQUEST_SPACING_MS)
  const withTranscript = shapeHasSection(look.shape ?? DEFAULT_SHAPE, 'transcript')
  const note = await fetchListedNote(input, id, withTranscript)
  return note === null ? null : meetingNote(note, tags, look)
}

/** The app's options (My notes, Transcript) as the sections they turn on. */
function shapeOfOptions(options: Readonly<Record<string, boolean>>): NoteShape {
  return {
    properties: DEFAULT_SHAPE.properties,
    body: [
      { id: 'summary', on: true },
      { id: 'my_notes', on: options['privateNotes'] === true },
      { id: 'transcript', on: options['transcript'] === true },
    ],
  }
}

async function* fetchNotes(input: ConnectorFetchInput): AsyncIterable<ConnectorNote> {
  const look: GranolaLook = { shape: shapeOfOptions(input.options) }
  let cursor: string | null = null
  do {
    const page = await fetchGranolaPage({ ...input, cursor })
    for (const id of page.ids) {
      if (input.isStale()) {
        return
      }
      // Meeting notes are written once, so a known meeting needs no detail fetch.
      if (await input.hasNote(id)) {
        continue
      }
      const note = await fetchGranolaMeeting(input, id, input.tags, look)
      if (note !== null) {
        yield note
      }
    }
    cursor = page.next
  } while (cursor !== null && !input.isStale())
}

/**
 * The Granola type's page: the columns every meeting carries, the folder,
 * and a table with the latest meeting first. Written once, when missing.
 */
export function granolaTypePageSource(
  type: string,
  folder: string,
  shape: NoteShape = DEFAULT_SHAPE,
): string {
  const frontmatter = upsertFrontmatter('', {
    ...TAG_DEFINITION_MARKER,
    properties: shapeTypeColumns(shape, [
      { name: 'Data', key: 'date', type: 'date' },
      { name: 'Ora', key: 'time', type: 'text' },
      { name: 'Partecipanti', key: 'attendees', type: 'multiselect' },
      { name: 'Cartelle Granola', key: 'granola_folders', type: 'multiselect' },
      { name: 'Link', key: 'granola_url', type: 'url' },
    ]),
    views: [
      {
        id: '8f2d6b1e-4c3a-4e9b-a7d5-2b6c9e1f0a38',
        name: 'Tabella',
        view: 'table',
        sorts: shapeTypeColumns(shape, [{ key: 'date', direction: 'desc' }]),
      },
    ],
    ...(folder === '' ? {} : { folder }),
  })
  return `${frontmatter}# ${type}\n\nUna nota per ogni riunione registrata con Granola, con il riassunto. Kore Cloud aggiunge qui le riunioni nuove ogni 15 minuti.\n`
}

/** The Granola connector. */
export const granolaConnector: Connector = {
  id: 'granola',
  label: 'Granola',
  description: 'Meeting notes with Granola’s AI summary, one note per meeting.',
  idKey: 'granola_id',
  defaultFolder: 'Granola',
  defaultPattern: '{date} {title}',
  patternFields: ['title', 'date', 'time', 'month', 'year', 'folder'],
  exampleFields: {
    title: 'Weekly sync',
    date: '2026-11-17',
    time: '09.30',
    month: '2026-11',
    year: '2026',
    folder: 'Team',
  },
  defaultTags: ['meeting'],
  options: [
    {
      key: 'privateNotes',
      label: 'My notes',
      description: 'What you typed in Granola during the meeting, under the summary.',
    },
    {
      key: 'transcript',
      label: 'Transcript',
      description: 'The full conversation at the end of the note.',
    },
  ],
  dailyHeading: 'Meetings',
  tokenUrl: 'https://docs.granola.ai/help-center/sharing/integrations/granola-api',
  tokenHint:
    'Create the key with both Personal notes and Public notes. With Public notes alone, Kore sees only meetings shared with your workspace.',
  tokenLabel: 'API key',
  tokenNoun: 'API key',
  overlapMs: 3 * 24 * 60 * 60 * 1000,
  verify,
  fetchNotes,
}

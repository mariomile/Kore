import { sql } from 'kysely'
import { db } from './db'

/**
 * "On this day" for a daily note: what the vault holds about the same
 * calendar day. Two read-only projections over the index —
 *
 * - notes **made that day**: a note whose `created` (or `date`) frontmatter
 *   property starts with the day's ISO date. Meeting notes, clippings and
 *   Obsidian notes carry it; the index's mtime can't stand in, because it
 *   moves with every later edit.
 * - **earlier years**: the daily notes of the same month and day in previous
 *   years, plus the notes made on those days, newest year first.
 *
 * Local display only (titles and previews never leave the device), so
 * private notes are included like in every other list. Templates are not.
 */

/** Frontmatter keys that date a note's creation, in Obsidian's conventions. */
export const CREATED_PROPERTY_KEYS: readonly string[] = ['created', 'date']

/** One note surfaced for a day. */
export interface DayNote {
  path: string
  title: string
  /** The daily note's ISO date, `null` for a regular note. */
  dailyDate: string | null
  /** The first lines of the note body, as indexed. */
  preview: string
}

/** One earlier year of the same calendar day. */
export interface OnThisDayYear {
  year: number
  /** That year's daily note, when it exists and has content. */
  daily: DayNote | null
  /** Notes made that day, title order. */
  made: DayNote[]
}

export interface OnThisDay {
  /** Notes made on the day itself, title order. */
  made: DayNote[]
  /** Earlier years that have something, newest first. */
  years: OnThisDayYear[]
}

export interface OnThisDayOptions {
  /** How many earlier years to list at most. */
  yearLimit: number
}

const ISO_DATE = /^(\d{4})-(\d{2})-(\d{2})$/

/**
 * Load {@link OnThisDay} for the ISO `date`. Returns an empty result for a
 * malformed date rather than throwing: the caller is a route parameter.
 */
export async function loadOnThisDay(
  date: string,
  { yearLimit }: OnThisDayOptions,
): Promise<OnThisDay> {
  const match = ISO_DATE.exec(date)
  if (match === null) {
    return { made: [], years: [] }
  }
  const monthDay = `${match[2]}-${match[3]}`
  const madeDay = sql<string>`substr(note_properties.value, 1, 10)`

  const [dailyRows, madeRows] = await Promise.all([
    db
      .selectFrom('notes')
      .where('dailyDate', 'like', `%-${monthDay}`)
      .where('dailyDate', '<', date)
      .where('preview', '!=', '')
      .select(['path', 'title', 'dailyDate', 'preview'])
      .execute(),
    db
      .selectFrom('noteProperties')
      .innerJoin('notes', 'notes.path', 'noteProperties.notePath')
      .where('noteProperties.key', 'in', CREATED_PROPERTY_KEYS)
      .where(madeDay, 'like', `%-${monthDay}`)
      .where(madeDay, '<=', date)
      .where(sql<boolean>`${madeDay} glob '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'`)
      .where('notes.kind', '=', 'note')
      .where('notes.dailyDate', 'is', null)
      .select([
        'notes.path',
        'notes.title',
        'notes.dailyDate',
        'notes.preview',
        sql<string>`min(${madeDay})`.as('madeOn'),
      ])
      .groupBy('notes.path')
      .orderBy('notes.title')
      .execute(),
  ])

  const made: DayNote[] = []
  const years = new Map<number, OnThisDayYear>()
  const yearEntry = (year: number): OnThisDayYear => {
    let entry = years.get(year)
    if (entry === undefined) {
      entry = { year, daily: null, made: [] }
      years.set(year, entry)
    }
    return entry
  }

  for (const { madeOn, ...note } of madeRows) {
    if (madeOn === date) {
      made.push(note)
    } else {
      yearEntry(Number(madeOn.slice(0, 4))).made.push(note)
    }
  }
  for (const note of dailyRows) {
    if (note.dailyDate !== null) {
      yearEntry(Number(note.dailyDate.slice(0, 4))).daily = note
    }
  }

  const earlier = [...years.values()]
    .sort((left, right) => right.year - left.year)
    .slice(0, yearLimit)
  return { made, years: earlier }
}

import { sql } from 'kysely'
import { db } from './db'
import { CREATED_PROPERTY_KEYS } from './on-this-day'

/**
 * What each day of a date range holds, at a glance: the month view the Mac
 * daily page zooms out to. One row per day that has anything: a daily note
 * with content, open tasks due that day, or notes made that day (the same
 * `created`/`date` frontmatter rule as "On this day"). Local display only,
 * so private notes count like in every other list.
 */
export interface DayDigest {
  /** ISO `YYYY-MM-DD`. */
  date: string
  /** The daily note's first lines, as indexed; `''` without one. */
  preview: string
  /** Checked tasks in the day's own daily note. */
  tasksDone: number
  /** All tasks in the day's own daily note. */
  tasksTotal: number
  /** Open tasks anywhere in the vault scheduled for the day. */
  tasksDue: number
  /** Notes (not dailies) made that day. */
  notesMade: number
}

function emptyDigest(date: string): DayDigest {
  return { date, preview: '', tasksDone: 0, tasksTotal: 0, tasksDue: 0, notesMade: 0 }
}

/** {@link DayDigest} rows for the days within `[start, end]` (inclusive), ascending. */
export async function loadDayDigests(start: string, end: string): Promise<DayDigest[]> {
  const madeDay = sql<string>`substr(note_properties.value, 1, 10)`
  const [dailyRows, dueRows, madeRows] = await Promise.all([
    db
      .selectFrom('notes')
      .leftJoin('tasks', 'tasks.notePath', 'notes.path')
      .where('notes.dailyDate', '>=', start)
      .where('notes.dailyDate', '<=', end)
      .select([
        'notes.dailyDate',
        'notes.preview',
        sql<number>`count(tasks.note_path)`.as('tasksTotal'),
        sql<number>`coalesce(sum(tasks.checked), 0)`.as('tasksDone'),
      ])
      .groupBy('notes.path')
      .execute(),
    db
      .selectFrom('tasks')
      .where('dueDate', '>=', start)
      .where('dueDate', '<=', end)
      .where('checked', '=', 0)
      .select(['dueDate', sql<number>`count(*)`.as('count')])
      .groupBy('dueDate')
      .execute(),
    db
      .selectFrom('noteProperties')
      .innerJoin('notes', 'notes.path', 'noteProperties.notePath')
      .where('noteProperties.key', 'in', CREATED_PROPERTY_KEYS)
      .where(madeDay, '>=', start)
      .where(madeDay, '<=', end)
      .where(sql<boolean>`${madeDay} glob '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'`)
      .where('notes.kind', '=', 'note')
      .where('notes.dailyDate', 'is', null)
      .select([madeDay.as('day'), sql<number>`count(distinct notes.path)`.as('count')])
      .groupBy(madeDay)
      .execute(),
  ])

  const days = new Map<string, DayDigest>()
  const day = (date: string): DayDigest => {
    let digest = days.get(date)
    if (digest === undefined) {
      digest = emptyDigest(date)
      days.set(date, digest)
    }
    return digest
  }
  for (const row of dailyRows) {
    if (row.dailyDate === null) continue
    Object.assign(day(row.dailyDate), {
      preview: row.preview,
      tasksDone: Number(row.tasksDone),
      tasksTotal: Number(row.tasksTotal),
    })
  }
  for (const row of dueRows) {
    if (row.dueDate !== null) day(row.dueDate).tasksDue = Number(row.count)
  }
  for (const row of madeRows) {
    day(row.day).notesMade = Number(row.count)
  }
  return [...days.values()].sort((left, right) => left.date.localeCompare(right.date))
}

import { dailyPath } from '@kore/core/graph/paths'
import { appendBlockUnderBacklinkedHeading } from '@kore/core/markdown/edit'
import type { NoteStore } from './store'

/**
 * "Link new notes in the daily note" from Kore Cloud: a synced source
 * queues one line per new note for its day, and the lines go under the
 * settings' heading once that day's daily note exists. Kore Cloud never
 * creates a daily note (the apps do, from the user's template), so a line
 * waits for it, as long as its day is today or yesterday.
 */

/** A line waiting for its daily note. */
export interface DailyLine {
  /** `YYYY-MM-DD`, in the user's zone. */
  date: string
  line: string
}

/** The local day (`YYYY-MM-DD`) of `date` in `timeZone`; UTC for a zone the runtime doesn't know. */
export function localDay(date: Date, timeZone: string): string {
  try {
    return new Intl.DateTimeFormat('en-CA', { timeZone }).format(date)
  } catch {
    return date.toISOString().slice(0, 10)
  }
}

/**
 * Put waiting entries into their daily notes as `lineOf` writes each (`null`:
 * the entry can't be linked any more, and goes), under
 * `heading` (`false`: the link is off, and entries waiting from before go
 * too); a line already in the note is not written again. A line is written
 * when it goes in, so it names where its note is then. Answers the entries
 * still waiting.
 */
export async function placeDailyLines<Entry extends { readonly date: string }>(
  store: NoteStore,
  pending: readonly Entry[],
  lineOf: (entry: Entry) => string | null | Promise<string | null>,
  heading: string | false,
  timeZone: string,
  author: string,
): Promise<Entry[]> {
  if (heading === false) {
    return []
  }
  const today = localDay(new Date(), timeZone)
  const yesterday = localDay(new Date(Date.now() - 86_400_000), timeZone)
  const waiting: Entry[] = []
  const byDate = new Map<string, Entry[]>()
  for (const entry of pending) {
    if (entry.date === today || entry.date === yesterday) {
      byDate.set(entry.date, [...(byDate.get(entry.date) ?? []), entry])
    }
  }
  for (const [date, entries] of byDate) {
    const daily = (await store.byDaily(date)) ?? (await store.get(dailyPath(date)))
    if (daily === null) {
      waiting.push(...entries)
      continue
    }
    const lines = await Promise.all(entries.map(async (entry) => await lineOf(entry)))
    const fresh = lines.filter(
      (line): line is string => line !== null && !daily.source.includes(line),
    )
    if (fresh.length === 0) {
      continue
    }
    const source = appendBlockUnderBacklinkedHeading(daily.source, heading, fresh.join('\n'))
    const outcome = await store.write({
      path: daily.path,
      source,
      baseVersion: daily.version,
      author,
    })
    if (outcome.status !== 'ok') {
      waiting.push(...entries)
    }
  }
  return waiting
}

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
 * Put waiting lines into their daily notes, under `heading` (`false`: the
 * link is off, and lines waiting from before go too); a line already in the
 * note is not written again. Answers the lines still waiting.
 */
export async function placeDailyLines(
  store: NoteStore,
  pending: readonly DailyLine[],
  heading: string | false,
  timeZone: string,
  author: string,
): Promise<DailyLine[]> {
  if (heading === false) {
    return []
  }
  const today = localDay(new Date(), timeZone)
  const yesterday = localDay(new Date(Date.now() - 86_400_000), timeZone)
  const waiting: DailyLine[] = []
  const byDate = new Map<string, string[]>()
  for (const entry of pending) {
    if (entry.date !== today && entry.date !== yesterday) {
      continue
    }
    byDate.set(entry.date, [...(byDate.get(entry.date) ?? []), entry.line])
  }
  for (const [date, lines] of byDate) {
    const daily = (await store.byDaily(date)) ?? (await store.get(dailyPath(date)))
    if (daily === null) {
      waiting.push(...lines.map((line) => ({ date, line })))
      continue
    }
    const fresh = lines.filter((line) => !daily.source.includes(line))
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
      waiting.push(...lines.map((line) => ({ date, line })))
    }
  }
  return waiting
}

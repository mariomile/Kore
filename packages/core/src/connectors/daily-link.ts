import { isAppError } from '../errors'
import { readNote, writeNote } from '../graph/commands'
import { dailyPath } from '../graph/paths'
import { withDailyLinks, type DailyLinkEntry } from './daily-link-line'

/** The app's half of "Link new notes in the daily note" (see `./daily-link-line`): reading and writing the daily notes. */

async function readOrEmpty(path: string, generation: number): Promise<string> {
  try {
    return await readNote(path, generation)
  } catch (cause) {
    if (isAppError(cause) && cause.kind === 'notFound') {
      return ''
    }
    throw cause
  }
}

/** Write `entries` into their daily notes, one write per day. */
export async function linkInDailyNotes(
  entries: readonly DailyLinkEntry[],
  heading: string,
  generation: number,
): Promise<void> {
  const byDate = new Map<string, DailyLinkEntry[]>()
  for (const entry of entries) {
    byDate.set(entry.date, [...(byDate.get(entry.date) ?? []), entry])
  }
  for (const [date, dayEntries] of byDate) {
    const path = dailyPath(date)
    const source = await readOrEmpty(path, generation)
    const next = withDailyLinks(source, heading, dayEntries)
    if (next !== source) {
      await writeNote(path, next, generation)
    }
  }
}

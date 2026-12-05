/**
 * Daily-note filenames in moment's format tokens, as Obsidian's Daily Notes
 * and Periodic Notes plugins write them: parse a format, then name the file
 * for a date and read a date back from a path. Pure and synchronous; the
 * open graph's layout picks the folder and format (`paths.ts`).
 */

/**
 * One piece of a parsed daily format: a date field or literal text. Names
 * (`MMMM` → `December`, `ddd` → `Thu`) are moment's English defaults; the
 * weekday is derived from the date, so it only has to spell the right day.
 */
export type DailyFormatPart =
  | { readonly kind: 'year' }
  | {
      readonly kind: 'month'
      readonly style: 'padded' | 'plain' | 'long' | 'short'
    }
  | { readonly kind: 'day'; readonly style: 'padded' | 'plain' | 'ordinal' }
  | { readonly kind: 'weekday'; readonly style: 'long' | 'short' }
  | { readonly kind: 'literal'; readonly text: string }

export const MONTH_NAMES = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
] as const

/** Sunday first, as `Date#getUTCDay` counts. */
export const WEEKDAY_NAMES = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
] as const

const FORMAT_TOKENS: Readonly<Record<string, DailyFormatPart>> = {
  YYYY: { kind: 'year' },
  MMMM: { kind: 'month', style: 'long' },
  MMM: { kind: 'month', style: 'short' },
  MM: { kind: 'month', style: 'padded' },
  M: { kind: 'month', style: 'plain' },
  Do: { kind: 'day', style: 'ordinal' },
  DD: { kind: 'day', style: 'padded' },
  D: { kind: 'day', style: 'plain' },
  dddd: { kind: 'weekday', style: 'long' },
  ddd: { kind: 'weekday', style: 'short' },
}

const FORMAT_TOKEN_RE = /\[([^\]]*)\]|YYYY|MMMM|MMM|MM|M|Do|DD|D|dddd|ddd|[A-Za-z]+|[^A-Za-z[]+/g

/**
 * Parse a moment-style daily format into parts, or `null` when it uses a
 * token Kore can't round-trip (two-digit years, week numbers, day-of-year)
 * or omits a date field — such a format can't name exactly one file per day.
 * A field may repeat (`YYYY/MM/YYYY-MM-DD`, Obsidian's nested folders):
 * every spelling comes from the same date, and reading a path back checks
 * they agree.
 */
export function parseDailyFormat(format: string): readonly DailyFormatPart[] | null {
  const parts: DailyFormatPart[] = []
  for (const match of format.matchAll(FORMAT_TOKEN_RE)) {
    const token = match[0]
    const known = FORMAT_TOKENS[token]
    if (match[1] !== undefined) {
      parts.push({ kind: 'literal', text: match[1] })
    } else if (known !== undefined) {
      parts.push(known)
    } else if (/^[a-z]/i.test(token)) {
      return null
    } else {
      parts.push({ kind: 'literal', text: token })
    }
  }
  const has = (kind: DailyFormatPart['kind']): boolean => parts.some((part) => part.kind === kind)
  return has('year') && has('month') && has('day') ? parts : null
}

/** The ordinal suffix moment's English locale gives a day (`1st`, `12th`, `22nd`). */
export function ordinalSuffix(day: number): string {
  if (day % 100 >= 11 && day % 100 <= 13) {
    return 'th'
  }
  return day % 10 === 1 ? 'st' : day % 10 === 2 ? 'nd' : day % 10 === 3 ? 'rd' : 'th'
}

/** Reads one capture group back into an ISO field (`'12'` from `December`). */
type FieldReader = (text: string) => readonly ['year' | 'month' | 'day', string]

function readNumber(field: 'year' | 'month' | 'day'): FieldReader {
  return (text) => [field, text.padStart(2, '0')]
}

/** Short names are prefixes of long ones, so one lookup reads both. */
const readMonthName: FieldReader = (text) => [
  'month',
  String(MONTH_NAMES.findIndex((name) => name.startsWith(text)) + 1).padStart(2, '0'),
]

function escapeRegExp(text: string): string {
  return text.replaceAll(/[.*+?^${}()|[\]\\/]/g, String.raw`\$&`)
}

/** Moment's English short form of a month or weekday name (`Dec`, `Thu`). */
function shortName(name: string): string {
  return name.slice(0, 3)
}

/** `January|February|…`, or the short forms: a regex alternation. */
function namesAlternation(names: readonly string[], short: boolean): string {
  return names.map((name) => (short ? shortName(name) : name)).join('|')
}

/** A part's regex source and how its capture reads back (`null`: not read). */
function partSource(part: DailyFormatPart): {
  read: FieldReader | null
  source: string
} {
  switch (part.kind) {
    case 'literal':
      return { read: null, source: escapeRegExp(part.text) }
    case 'year':
      return { read: readNumber('year'), source: String.raw`(\d{4})` }
    case 'month':
      return part.style === 'long' || part.style === 'short'
        ? {
            read: readMonthName,
            source: `(${namesAlternation(MONTH_NAMES, part.style === 'short')})`,
          }
        : {
            read: readNumber('month'),
            source: part.style === 'padded' ? String.raw`(\d{2})` : String.raw`(\d{1,2})`,
          }
    case 'day':
      return {
        read: readNumber('day'),
        source:
          part.style === 'padded'
            ? String.raw`(\d{2})`
            : part.style === 'plain'
              ? String.raw`(\d{1,2})`
              : String.raw`(\d{1,2})(?:st|nd|rd|th)`,
      }
    case 'weekday':
      // Not read: the round trip in `date` checks it names the right day.
      return {
        read: null,
        source: `(?:${namesAlternation(WEEKDAY_NAMES, part.style === 'short')})`,
      }
  }
}

/** Day of the week (0 is Sunday) of an ISO date's parts, proleptic Gregorian. */
function weekdayOf(year: number, month: number, day: number): number {
  const utc = new Date(0)
  utc.setUTCFullYear(year, month - 1, day)
  return utc.getUTCDay()
}

function formatPart(part: DailyFormatPart, year: string, month: string, day: string): string {
  switch (part.kind) {
    case 'literal':
      return part.text
    case 'year':
      return year
    case 'month': {
      if (part.style === 'padded' || part.style === 'plain') {
        return part.style === 'padded' ? month : String(Number(month))
      }
      const name = MONTH_NAMES[Number(month) - 1] ?? month
      return part.style === 'long' ? name : shortName(name)
    }
    case 'day':
      return part.style === 'padded'
        ? day
        : part.style === 'plain'
          ? String(Number(day))
          : `${Number(day)}${ordinalSuffix(Number(day))}`
    case 'weekday': {
      const name = WEEKDAY_NAMES[weekdayOf(Number(year), Number(month), Number(day))] ?? ''
      return part.style === 'long' ? name : shortName(name)
    }
  }
}

/** A daily folder and format, compiled: the file for a date, the date of a file. */
export interface DailyPathCodec {
  /** Graph-relative path for ISO parts (`'2026'`, `'12'`, `'04'`). */
  readonly path: (year: string, month: string, day: string) => string
  /**
   * The ISO date a path names, shape-checked only, or `null`. A path that
   * doesn't spell the date exactly as {@link path} would (an unpadded day
   * under a padded format, repeated fields that disagree, the wrong weekday)
   * is not a daily.
   */
  readonly date: (path: string) => string | null
}

/**
 * Compile a daily folder (`''` is the vault root) and format. A format
 * {@link parseDailyFormat} refuses falls back to `YYYY-MM-DD`; layouts only
 * install formats that parse, so this covers a hand-built one.
 */
export function compileDailyPathCodec(folder: string, format: string): DailyPathCodec {
  const parts = parseDailyFormat(format) ?? parseDailyFormat('YYYY-MM-DD') ?? []
  const prefix = folder === '' ? '' : `${folder}/`
  const readers: FieldReader[] = []
  let source = `^${escapeRegExp(prefix)}`
  for (const part of parts) {
    const { read, source: partPattern } = partSource(part)
    if (read !== null) {
      readers.push(read)
    }
    source += partPattern
  }
  const pattern = new RegExp(String.raw`${source}\.md$`)
  const path = (year: string, month: string, day: string): string =>
    `${prefix}${parts.map((part) => formatPart(part, year, month, day)).join('')}.md`
  const date = (candidate: string): string | null => {
    const match = pattern.exec(candidate)
    if (match === null) {
      return null
    }
    const values = { year: '', month: '', day: '' }
    for (const [index, read] of readers.entries()) {
      const [field, value] = read(match[index + 1] ?? '')
      values[field] = value
    }
    if (path(values.year, values.month, values.day) !== candidate) {
      return null
    }
    return `${values.year}-${values.month}-${values.day}`
  }
  return { path, date }
}

import { splitFrontmatter } from '../markdown/frontmatter'
import { fileName } from '../sync/mass-deletion'

/**
 * Telling that the note gone from one path is the one now at another. A sync
 * sees two files, one gone and one new, and only their text ties them. What
 * follows can't be undone (a private note takes the history of its earlier
 * paths along), so when in doubt they are two notes.
 */

/** Letters and digits a line needs to say something of its own: shorter ones are in many notes. */
const LINE_LETTERS = 6
/** Letters and digits two notes need to have in common, unless they are equal. */
const SHARED_LETTERS = 10
/** A note with fewer has too little text for an edit to leave enough of it. */
const LITTLE_LETTERS = 40
/** How much of a longer note has to be left after an edit. */
const SHARE_LEFT = 0.6

/** A note's text as {@link isSameNote} compares it. */
export interface NoteText {
  readonly body: string
  /** The lines that say something, each with its letters and digits counted. */
  readonly lines: ReadonlyMap<string, number>
  /** All of them counted. */
  readonly letters: number
  /** Whether it has a line of any length that is no part of a template. */
  readonly hasContent: boolean
}

function lettersIn(line: string): number {
  return line.match(/[\p{L}\p{N}]/gu)?.length ?? 0
}

/** `source` ready to be compared, without its properties. */
export function noteText(source: string): NoteText {
  const body = splitFrontmatter(source).body.replaceAll('\r\n', '\n').trim()
  const lines = new Map<string, number>()
  let letters = 0
  let hasContent = false
  for (const line of body.split('\n')) {
    // A list's marks are no words, so a task is the same once it is done.
    // A link's folder changes when the folder is renamed.
    const words = line
      .replace(/^[\s>]*(?:(?:[-*+]|\d+[.)])\s+(?:\[.\](?=\s|$))?)?/, '')
      .replaceAll(/\[\[[^\]|]*\//g, '[[')
      .trim()
    const count = lettersIn(words)
    // Headings, labels such as `Attendees:` and questions come with a template.
    if (count === 0 || /^#{1,6}\s|[:?]$/.test(words)) {
      continue
    }
    hasContent = true
    if (count >= LINE_LETTERS && !lines.has(words)) {
      lines.set(words, count)
      letters += count
    }
  }
  return { body, lines, letters, hasContent }
}

/** How many letters and digits of `gone` are in `now` when both are one note, or 0 when they are two. */
function lettersKept(now: NoteText, gone: NoteText): number {
  let kept = 0
  for (const [line, count] of gone.lines) {
    kept += now.lines.has(line) ? count : 0
  }
  const needed = gone.letters < LITTLE_LETTERS ? gone.letters : gone.letters * SHARE_LEFT
  // One that merely quotes the other holds more text of its own.
  return kept >= SHARED_LETTERS && kept >= needed && kept * 2 >= now.letters ? kept : 0
}

/** Whether the note with the text `now` is the one that had the text `gone`, renamed and maybe edited. */
export function isSameNote(now: NoteText, gone: NoteText): boolean {
  return (gone.hasContent && now.body === gone.body) || lettersKept(now, gone) > 0
}

/** A note at its path. */
interface PlacedNote {
  readonly path: string
  readonly source: string
}

/**
 * The notes in `gone` that are now in `made`, by the path of each: first those
 * with the same text, then those edited on the way, each with the one that
 * kept most of it.
 */
export function pairRenames(
  gone: readonly PlacedNote[],
  made: readonly PlacedNote[],
): Map<string, string> {
  const renames = new Map<string, string>()
  if (gone.length === 0 || made.length === 0) {
    return renames
  }
  const taken = new Set<string>()
  function pair(from: string, to: string | undefined): void {
    if (to !== undefined) {
      renames.set(from, to)
      taken.add(to)
    }
  }
  function pairEqual<Note extends PlacedNote>(
    from: readonly Note[],
    into: readonly Note[],
    keyOf: (note: Note) => string,
  ): void {
    const byKey = new Map<string, string[]>()
    for (const note of into) {
      const paths = byKey.get(keyOf(note))
      if (paths === undefined) {
        byKey.set(keyOf(note), [note.path])
      } else {
        paths.push(note.path)
      }
    }
    for (const note of from) {
      pair(note.path, byKey.get(keyOf(note))?.shift())
    }
  }
  // A note with nothing of its own is known by its file name and text together.
  pairEqual(gone, made, ({ path, source }) => `${fileName(path)}\0${source}`)
  const edited = gone
    .filter(({ path }) => !renames.has(path))
    .map((note) => ({ ...note, text: noteText(note.source) }))
    .filter(({ text }) => text.hasContent)
  if (edited.length === 0) {
    return renames
  }
  const candidates = made
    .filter(({ path }) => !taken.has(path))
    .map((note) => ({ ...note, text: noteText(note.source) }))
  pairEqual(edited, candidates, ({ text }) => text.body)
  for (const { path, text } of edited) {
    if (renames.has(path)) {
      continue
    }
    let best: string | undefined
    let most = 0
    for (const note of candidates) {
      const kept = taken.has(note.path) ? 0 : lettersKept(note.text, text)
      if (kept > most) {
        best = note.path
        most = kept
      }
    }
    pair(path, best)
  }
  return renames
}

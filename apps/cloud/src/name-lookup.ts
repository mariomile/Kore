import { foldKey } from '@kore/core/markdown/keys'
import { hasWords, phraseOf } from './link-names'
import { FILE_NAME } from './schema'

/**
 * How a query finds what goes by a name, whatever its capitals and accents.
 * SQLite folds ASCII capitals alone, so a name in ASCII has an index, and any
 * other is found by its words in full-text search and then compared with its
 * letters folded in SQL, as {@link foldKey} folds them.
 */

/** Letters one query folds itself: D1 takes no expression more than 100 deep. */
const MAX_FOLDED = 70

/** What {@link foldKey} makes of a letter that is not that letter's other case. */
const FOLDED_APART = [
  // A sigma ends a word as `ς`; a capital one says neither.
  ['ς', 'σ'],
  ['İ', 'i\u{307}'],
] as const

/** Names as a query compares them. */
export interface NameFolding {
  /** SQL for the text of `column` with its letters folded. */
  readonly column: (column: string) => string
  /** The value a name has there. */
  readonly key: (name: string) => string
}

function keyOf(name: string): string {
  return foldKey(name).replaceAll('ς', 'σ')
}

/** The spellings of the letters in `names`, each with the letter {@link foldKey} makes of it. */
function foldsOf(names: readonly string[]): (readonly [from: string, to: string])[] {
  const text = names.map(keyOf).join(' ')
  const letters = [...new Set(text.match(/\P{ASCII}/gu))]
  return [
    ...FOLDED_APART.filter(([, folded]) => text.includes(folded)),
    ...letters.flatMap((letter) => {
      const capital = letter.toUpperCase()
      // A Mac spells an accent on its own, after its letter.
      const spellings = [capital, capital.normalize('NFD'), letter.normalize('NFD')]
      return [...new Set(spellings.map(asciiLower))]
        .filter((spelling) => spelling !== letter && keyOf(spelling) === letter)
        .map((spelling) => [spelling, letter] as const)
    }),
    // A letter with two accents before the one with the first of them.
  ].toSorted(([left], [right]) => right.length - left.length)
}

/** Folds in `names`, and in what is compared with them, the letters they have, up to {@link MAX_FOLDED}. */
export function foldingOf(names: readonly string[]): NameFolding {
  const folds = foldsOf(names).slice(0, MAX_FOLDED)
  return {
    column: (column) =>
      folds.reduce((sql, [from, to]) => `replace(${sql}, '${from}', '${to}')`, `lower(${column})`),
    key: keyOf,
  }
}

/** `keys` in as few groups as have no more letters each than one query folds: names of two alphabets may not fit in one. */
function foldable(keys: readonly string[]): string[][] {
  const groups: string[][] = []
  for (const key of keys) {
    const group = groups.at(-1)
    if (group !== undefined && foldsOf([...group, key]).length <= MAX_FOLDED) {
      group.push(key)
    } else {
      groups.push([key])
    }
  }
  return groups
}

/** `text` as SQLite's `lower` has it, which folds ASCII capitals only. */
function asciiLower(text: string): string {
  return text.replaceAll(/[A-Z]/g, (letter) => letter.toLowerCase())
}

/** The `WHERE` of one query on `notes`, and the values it binds from `?1` on. */
export interface NameLookup {
  readonly where: string
  readonly values: readonly string[]
}

/** `?1, ?2, …` for a list bound as parameters, or from `?first` on. */
export function parameters(values: readonly unknown[], first = 1): string {
  return values.map((_, index) => `?${index + first}`).join(', ')
}

/** Something of a note that names it, and where to look for it. */
interface NameIndex {
  /** SQL for the name; an index has it with `NOCASE`. */
  readonly column: string
  /** What ends every name there. */
  readonly suffix: string
  readonly words: 'notes_fts' | 'notes_about'
  /** What to ask `words` for `name`. */
  readonly match: (name: string) => string
}

const TITLES: NameIndex = {
  column: 'title',
  suffix: '',
  words: 'notes_fts',
  match: (name) => `title : ^${phraseOf(name)}`,
}

const FILE_NAMES: NameIndex = {
  column: FILE_NAME,
  suffix: '.md',
  words: 'notes_about',
  match: (name) => `path : ${phraseOf(`${name}.md`)}`,
}

/** Whether `key` needs its words looked up: an index in SQLite's own order can't tell its capitals. */
function isAccented(key: string): boolean {
  return /\P{ASCII}/u.test(key) && hasWords(key)
}

function plainLookup(keys: readonly string[], { column, suffix }: NameIndex): NameLookup {
  return {
    where: `${column} COLLATE NOCASE IN (${parameters(keys)})`,
    values: keys.map((key) => `${key}${suffix}`),
  }
}

function accentedLookup(
  keys: readonly string[],
  { column, suffix, words, match }: NameIndex,
): NameLookup {
  const folding = foldingOf(keys)
  return {
    where: `id IN (SELECT rowid FROM ${words} WHERE ${words} MATCH ?1)
      AND trim(${folding.column(column)}) IN (${parameters(keys, 2)})`,
    values: [keys.map(match).join(' OR '), ...keys.map((key) => `${folding.key(key)}${suffix}`)],
  }
}

function lookupsIn(index: NameIndex, names: readonly string[]): NameLookup[] {
  const keys = [...new Set(names.map(foldKey))]
  const accented = keys.filter(isAccented)
  const plain = keys.filter((key) => !isAccented(key))
  // An empty `IN ()` would walk the whole index it names.
  return [
    ...(plain.length === 0 ? [] : [plainLookup(plain, index)]),
    ...foldable(accented).map((group) => accentedLookup(group, index)),
  ]
}

/** Where the notes titled `title` are. */
export function titleLookup(title: string): NameLookup {
  const key = foldKey(title)
  return isAccented(key) ? accentedLookup([key], TITLES) : plainLookup([key], TITLES)
}

/** Where the notes titled as one of `names` are. */
export function titleLookups(names: readonly string[]): NameLookup[] {
  return lookupsIn(TITLES, names)
}

/** Where the notes in a file called as one of `names` are. */
export function fileLookups(names: readonly string[]): NameLookup[] {
  return lookupsIn(FILE_NAMES, names)
}

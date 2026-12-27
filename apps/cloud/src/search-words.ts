import { hasWords, phraseOf } from './link-names'

/** What a query asks of the words of a note. */
export interface SearchWords {
  /** Words and `"exact phrases"` a note must hold, each as FTS5 reads it. */
  readonly wanted: readonly string[]
  /** `-words` and `-"phrases"` it must not. */
  readonly unwanted: readonly string[]
}

/** Shorter words match whole: `art` is not `article`. */
const MIN_PREFIX = 4

/** One word as FTS5 takes it: a longer one, or the one still being typed, stands for all that start so. */
function wordTerm(word: string, isLast: boolean): string {
  return `${phraseOf(word)}${isLast || word.length >= MIN_PREFIX ? '*' : ''}`
}

/** `query` read as words; whatever else it holds is never FTS5 syntax. */
export function searchWords(query: string): SearchWords {
  const wanted: string[] = []
  const unwanted: string[] = []
  const tokens = query.match(/(?<=^|\s)-?"[^"]+"|\S+/gu) ?? []
  for (const [index, token] of tokens.entries()) {
    const terms = /^-?"[^"]+"$/.test(token)
      ? [phraseOf(token)]
      : (token.match(/[\p{L}\p{N}_]+/gu) ?? []).map((word, at, words) =>
          wordTerm(word, index === tokens.length - 1 && at === words.length - 1),
        )
    const isUnwanted = /^-["\p{L}\p{N}]/u.test(token)
    ;(isUnwanted ? unwanted : wanted).push(...terms.filter(hasWords))
  }
  return { wanted, unwanted }
}

/** The FTS5 query for the notes that hold every wanted word. */
export function allWords({ wanted, unwanted }: SearchWords): string {
  const all = wanted.join(' AND ')
  return unwanted.length === 0 ? all : `(${all}) NOT (${unwanted.join(' OR ')})`
}

/** The FTS5 query for the notes that hold some of the wanted words and not all; null when there is but one. */
export function someWords({ wanted, unwanted }: SearchWords): string | null {
  if (wanted.length < 2) {
    return null
  }
  const no = [`(${wanted.join(' AND ')})`, ...unwanted].join(' OR ')
  return `(${wanted.join(' OR ')}) NOT (${no})`
}

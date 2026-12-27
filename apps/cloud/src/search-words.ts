import type { PropertyCondition } from '@kore/core/tags/property-test'
import { lastName } from '@kore/core/tags/property-test'
import { typeKey } from '@kore/core/tags/type-contract'
import { hasWords, phraseOf } from './link-names'
import { ToolError } from './tool-error'

/** What an agent asks for, as the full-text indexes take it: its own words are never FTS5 syntax. */

/** What a query asks of the words of a note. */
export interface SearchWords {
  /** Words and `"exact phrases"` a note must hold, each as FTS5 reads it. */
  readonly wanted: readonly string[]
  /** `-words` and `-"phrases"` it must not. */
  readonly unwanted: readonly string[]
}

/** Shorter words match whole: `art` is not `article`. */
const MIN_PREFIX = 4

/** The most words one search takes: each costs a walk of the index. */
const MAX_WORDS = 32

/** `query` read as words. */
export function searchWords(query: string): SearchWords {
  const wanted: string[] = []
  const unwanted: string[] = []
  const tokens = query.normalize('NFC').match(/(?<=^|\s)-?"[^"]+"|\S+/gu) ?? []
  for (const [index, token] of tokens.entries()) {
    const isPhrase = /^-?"[^"]+"$/.test(token)
    const words = isPhrase ? [token] : (token.match(/[\p{L}\p{N}_]+/gu) ?? [])
    if (/^-["\p{L}\p{N}]/u.test(token)) {
      unwanted.push(...words.filter(hasWords).map(phraseOf))
      continue
    }
    const isLast = index === tokens.length - 1
    for (const [at, word] of words.entries()) {
      // A longer word, or the one still being typed, stands for all that start so.
      const isPrefix =
        !isPhrase && (word.length >= MIN_PREFIX || (isLast && at === words.length - 1))
      if (hasWords(word)) {
        wanted.push(`${phraseOf(word)}${isPrefix ? '*' : ''}`)
      }
    }
  }
  if (wanted.length + unwanted.length > MAX_WORDS) {
    throw new ToolError(`\`query\` has more than ${MAX_WORDS} words: pass the few that tell`)
  }
  if (wanted.length === 0 && unwanted.length > 0) {
    throw new ToolError('`query` needs a word to look for beside those to leave out')
  }
  return { wanted, unwanted }
}

/** The notes that hold every wanted word. */
export function allWords({ wanted, unwanted }: SearchWords): string {
  const all = wanted.join(' AND ')
  return unwanted.length === 0 ? all : `(${all}) NOT (${unwanted.join(' OR ')})`
}

/** The notes that hold some of the wanted words and not all; null when there is but one. */
export function someWords({ wanted, unwanted }: SearchWords): string | null {
  if (wanted.length < 2) {
    return null
  }
  const no = [`(${wanted.join(' AND ')})`, ...unwanted].join(' OR ')
  return `(${wanted.join(' OR ')}) NOT (${no})`
}

/** The notes that may carry one of `tags`: `a/b` is two words in a row to the index, so more may match. */
export function anyTag(tags: readonly string[]): string {
  return `tags : (${tags.map((tag) => phraseOf(typeKey(tag))).join(' OR ')})`
}

/** The notes whose frontmatter may meet `conditions`; null when no word tells. */
export function propertyWords(conditions: readonly PropertyCondition[]): string | null {
  const phrases = conditions.flatMap(({ key, test }) => {
    const names = test.kind === 'any' ? test.values.map((value) => lastName(String(value))) : []
    // A number has more than one spelling; a text has its words.
    const isTold = names.length > 0 && names.every((name) => /\p{L}/u.test(name))
    return [
      ...(hasWords(key) ? [phraseOf(key)] : []),
      ...(isTold ? [`(${names.map(phraseOf).join(' OR ')})`] : []),
    ]
  })
  return phrases.length === 0 ? null : phrases.join(' AND ')
}

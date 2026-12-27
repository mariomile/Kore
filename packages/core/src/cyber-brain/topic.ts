/**
 * What of a memory is on a topic, by its words (SPEC 4.10). Mirrors
 * `cyber-brain/scripts/core.mjs`; the vectors of `brief-vectors.json` hold both.
 */

/** The words that one word of a topic stands for, folded: its singular and plural, or more. */
export interface TopicWord {
  /** They all start so. */
  readonly text: string
  /** And end with one of these; any way when null, for a text long enough to tell by itself. */
  readonly endings: readonly string[] | null
}

/** Words that say nothing of a subject, in the languages the kit is used in. `ai` stays: it is one. */
const SMALL_WORDS = new Set(
  (
    'the an of to in on at for with and or from by is are be how what about my our ' +
    'il lo la gli le un uno una di da con su per tra fra ed del della dei delle dello degli al alla ' +
    'alle allo agli dal dalla dai nel nella nei nelle sul sulla sui che come cosa sono non mio mia miei'
  ).split(' '),
)

/** The keys nearly every note has: in its frontmatter their names say nothing of what it is about. */
export const USUAL_KEYS = [
  'type',
  'tags',
  'status',
  'date',
  'created',
  'updated',
  'title',
  'description',
  'agent',
] as const

/** A longer topic is a text, and says what it is about in its first words. */
const MAX_WORDS = 16

/** With this many items that hold every word, those that hold only some are not worth a look. */
export const ENOUGH = 3

/** A Latin letter with an accent, written as one character or with its marks after it. */
const ACCENTED_RE = /\p{Script=Latin}\p{M}+|[\u{C0}-\u{24F}\u{1E00}-\u{1EFF}]/gu

/** `text` without case, or the accents of Latin letters: in other scripts a mark makes another letter. */
export function foldText(text: string): string {
  // A brief folds thousands of lines, nearly all plain: the marks are looked for only when there are any.
  const isPlain = /^\p{ASCII}*$/u.test(text)
  return (
    isPlain
      ? text
      : text
          .normalize('NFC')
          .replaceAll(ACCENTED_RE, (letter) => letter.normalize('NFD').replaceAll(/\p{M}/gu, ''))
  ).toLowerCase()
}

/** The words of `text` without case, accents or punctuation, a space between them. */
export function foldWords(text: string): string {
  return (
    foldText(text)
      .match(/[\p{L}\p{N}]+/gu)
      ?.join(' ') ?? ''
  )
}

/** What may follow a short word that ended with a vowel, in English and Italian: `cas` is `casa`, `case`, `cases`. */
const VOWEL_ENDINGS = ['a', 'e', 'i', 'o', 'y', 'es', 'ie', 'ies', 'he', 'hi']

/** And one that ended with a consonant: `app` is `app` and `apps`, not `apple`. */
const PLURAL_ENDINGS = ['', 's', 'es']

/** What `word` stands for: itself in the singular and plural, and longer words when it is long enough. */
function wordForms(word: string): TopicWord {
  if (!/\p{L}$/u.test(word)) {
    return { text: word, endings: [''] }
  }
  if (word.length < 4) {
    return { text: word, endings: PLURAL_ENDINGS }
  }
  const singular = word
    .replace(/ies$/, 'y')
    .replace(/(x|ch|sh|ss|z)es$/, '$1')
    .replace(/(?<![isu])s$/, '')
  if (!/[aeiouy]$/.test(singular)) {
    return { text: singular, endings: singular.length < 4 ? PLURAL_ENDINGS : null }
  }
  const text = singular.slice(0, -1).replace(/(?<=[cg])h$/, '')
  // The word as it is, too: `atlas` is no plural.
  const endings = [...new Set([...VOWEL_ENDINGS, word.slice(text.length)])]
  return { text, endings: text.length < 5 ? endings : null }
}

/** The first words of `topic` that tell what it is about; any when none does. */
export function topicWords(topic: string): TopicWord[] {
  const all = foldWords(topic).split(' ').filter(Boolean)
  const telling = all.filter(
    (word) => !SMALL_WORDS.has(word) && (word.length > 1 || /\p{N}/u.test(word)),
  )
  const forms = (telling.length > 0 ? telling : all).map(wordForms)
  // By their text, so that a word and its plural are one.
  return [...new Map(forms.map((word) => [word.text, word])).values()].slice(0, MAX_WORDS)
}

function isInWord(char: string): boolean {
  return /[\p{L}\p{N}]/u.test(char)
}

/** Whether `folded` holds a word that `word` stands for. */
function holds(folded: string, { text, endings }: TopicWord): boolean {
  for (let at = folded.indexOf(text); at >= 0; at = folded.indexOf(text, at + 1)) {
    if (isInWord(folded.charAt(at - 1))) {
      continue
    }
    if (endings === null) {
      return true
    }
    let end = at + text.length
    while (isInWord(folded.charAt(end))) {
      end += 1
    }
    if (endings.includes(folded.slice(at + text.length, end))) {
      return true
    }
  }
  return false
}

/** An item that holds the words of a topic. */
export interface OnTopic<Item> {
  readonly item: Item
  /** It holds some of the words, not all. */
  readonly isPartial: boolean
}

/**
 * Those of `items` whose text holds every one of `words`, in their order; when
 * these are few, then those that hold over half, the most first, or, with
 * `half`, just half when none holds them all.
 */
export function onTopic<Item>(
  items: readonly Item[],
  textOf: (item: Item) => string,
  words: readonly TopicWord[],
  { half = false }: { readonly half?: boolean } = {},
): OnTopic<Item>[] {
  if (words.length === 0) {
    return []
  }
  const counted = items.map((item) => {
    const text = foldText(textOf(item))
    return { item, count: words.filter((word) => holds(text, word)).length }
  })
  const full = counted.filter(({ count }) => count === words.length)
  const least = words.length / 2 + (half && full.length === 0 ? 0 : 0.5)
  const some =
    full.length >= ENOUGH
      ? []
      : counted
          .filter(({ count }) => count < words.length && count >= least)
          .toSorted((left, right) => right.count - left.count)
  return [
    ...full.map(({ item }) => ({ item, isPartial: false })),
    ...some.map(({ item }) => ({ item, isPartial: true })),
  ]
}

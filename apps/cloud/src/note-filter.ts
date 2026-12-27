import { parseFrontmatter } from '@kore/core/markdown/frontmatter'
import { foldKey } from '@kore/core/markdown/keys'
import { relationTarget } from '@kore/core/tags/tag-type'
import { isOfType, type TypeDefinitions } from '@kore/core/tags/type-contract'
import { withMembership } from './field-links'
import { type FoundNote, frontmatterPhrase } from './note-finder'
import type { NoteStore } from './store'

/** What only the frontmatter tells of a note: its type and the values it holds. */

export type Scalar = string | number | boolean

/** What a property must hold: one of some values, or one between two. */
export type PropertyTest =
  | { readonly kind: 'any'; readonly values: readonly Scalar[] }
  | { readonly kind: 'range'; readonly from: Scalar | null; readonly to: Scalar | null }

export interface NoteFilter {
  readonly types: readonly string[]
  readonly properties: ReadonlyMap<string, PropertyTest>
}

/** A value to compare: the last name of a link's path, for a link may be written with or without it. */
function comparable(value: unknown): string {
  const text = String(value)
  const target = relationTarget(text)
  return foldKey(target === null ? text : target.replace(/^.*\//, '').replace(/\.md$/i, ''))
}

/** Whether `value` is past `bound` (1), short of it (-1), or as far as `bound` goes (0); null when they don't compare. */
function compare(value: unknown, bound: Scalar): number | null {
  if (typeof bound === 'number') {
    const number = typeof value === 'number' ? value : Number.parseFloat(String(value))
    return Number.isNaN(number) ? null : Math.sign(number - bound)
  }
  // A day stands for all of its hours.
  const end = String(bound)
  const start = String(value).slice(0, end.length)
  return start === end ? 0 : start < end ? -1 : 1
}

function passes(held: unknown, test: PropertyTest): boolean {
  const items: readonly unknown[] = Array.isArray(held) ? held : [held]
  const present = items.filter((item) => item !== null && item !== undefined && item !== '')
  if (test.kind === 'any') {
    const wanted = new Set(test.values.map(comparable))
    return present.some((item) => wanted.has(comparable(item)))
  }
  const { from, to } = test
  return present.some(
    (item) =>
      (from === null || (compare(item, from) ?? -1) >= 0) &&
      (to === null || (compare(item, to) ?? 1) <= 0),
  )
}

/** Whether `frontmatter` holds what every one of `tests` asks for. */
export function holds(
  frontmatter: Readonly<Record<string, unknown>>,
  tests: ReadonlyMap<string, PropertyTest>,
): boolean {
  const held = new Map(Object.entries(frontmatter).map(([key, value]) => [foldKey(key), value]))
  return [...tests].every(([key, test]) => passes(held.get(foldKey(key)), test))
}

/** The words the frontmatter of any note that passes `tests` has, for the database to go by. */
export function frontmatterWords(tests: ReadonlyMap<string, PropertyTest>): string[] {
  return [...tests].flatMap(([key, test]) => {
    // A number or a date has more than one spelling; a text has its words.
    const texts = test.kind === 'any' ? test.values : []
    const phrases = texts.map((value) =>
      typeof value === 'string' ? frontmatterPhrase(comparable(value)) : null,
    )
    const isTold = phrases.length > 0 && !phrases.includes(null)
    return [frontmatterPhrase(key), isTold ? `(${phrases.join(' OR ')})` : null].filter(
      (phrase) => phrase !== null,
    )
  })
}

/** Those of `notes` that `filter` lets through, in their order. */
export async function filtered(
  store: NoteStore,
  types: TypeDefinitions,
  notes: readonly FoundNote[],
  filter: NoteFilter,
): Promise<ReadonlySet<FoundNote>> {
  const held = notes.filter(
    ({ frontmatter }) =>
      filter.properties.size === 0 || holds(parseFrontmatter(frontmatter).data, filter.properties),
  )
  if (filter.types.length === 0) {
    return new Set(held)
  }
  // A note is of a type its tags say it is; one it only mentions says nothing.
  const typed = await withMembership(store, types, held, filter.types)
  return new Set(
    held.filter((_, index) =>
      typed[index]?.tags.some((tag) => filter.types.some((type) => isOfType(types, tag, type))),
    ),
  )
}

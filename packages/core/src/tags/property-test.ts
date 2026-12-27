import { foldKey } from '../markdown/keys'
import { relationTarget } from './tag-type'

/** What a search asks of the values in a note's frontmatter. */

export type Scalar = string | number | boolean

/** What a property must hold: one of some values, or one between two. */
export type PropertyTest =
  | { readonly kind: 'any'; readonly values: readonly Scalar[] }
  | { readonly kind: 'range'; readonly from: Scalar | null; readonly to: Scalar | null }

/** The test of one property. */
export interface PropertyCondition {
  /** Its name, in any casing. */
  readonly key: string
  readonly test: PropertyTest
}

/** `text` as the path or name of a note: a link without its brackets, heading and `.md`. */
function noteNamed(text: string): string {
  const target = relationTarget(text)?.split('#')[0] ?? text
  return target.trim().replace(/^\//, '').replace(/\.md$/i, '')
}

/** The last name in `text`, which it has however it spells a note: `Ada` of `[[People/Ada|her]]`. */
export function lastName(text: string): string {
  return noteNamed(text).replace(/^.*\//, '')
}

/** Whether a property that holds `held` holds `wanted`: the same text, or a link to the same note. */
function isSame(held: string, wanted: string): boolean {
  if (foldKey(held) === foldKey(wanted)) {
    return true
  }
  if (relationTarget(held) === null && relationTarget(wanted) === null) {
    return false
  }
  // A link may leave the folders out: they tell notes apart only where both have them.
  const names = [held, wanted].map(noteNamed)
  const [left = '', right = ''] = names.every((name) => name.includes('/'))
    ? names
    : names.map(lastName)
  return foldKey(left) === foldKey(right)
}

/** The number `text` is, whole; null when it says something else too. */
function wholeNumber(text: string): number | null {
  return text.trim() === '' || Number.isNaN(Number(text)) ? null : Number(text)
}

/** Whether `value` is past `bound` (1), short of it (-1), or as far as `bound` goes (0); null when they don't compare. */
function compare(value: Scalar, bound: Scalar): number | null {
  if (typeof bound === 'number') {
    const difference = Number.parseFloat(String(value)) - bound
    return Number.isNaN(difference) ? null : Math.sign(difference)
  }
  const end = String(bound)
  const [number, limit] = [String(value), end].map(wholeNumber)
  if (typeof number === 'number' && typeof limit === 'number') {
    return Math.sign(number - limit)
  }
  // A day stands for all of its hours.
  const start = String(value).slice(0, end.length)
  return start === end ? 0 : start < end ? -1 : 1
}

function isScalar(value: unknown): value is Scalar {
  return ['string', 'number', 'boolean'].includes(typeof value) && value !== ''
}

function passes(held: unknown, test: PropertyTest): boolean {
  const values = (Array.isArray(held) ? held : [held]).filter(isScalar)
  if (test.kind === 'any') {
    return values.some((value) =>
      test.values.some((wanted) => isSame(String(value), String(wanted))),
    )
  }
  const { from, to } = test
  return values.some(
    (value) =>
      (from === null || (compare(value, from) ?? -1) >= 0) &&
      (to === null || (compare(value, to) ?? 1) <= 0),
  )
}

/** Whether `properties`, a note's frontmatter, meet every one of `conditions`. */
export function meets(
  properties: Readonly<Record<string, unknown>>,
  conditions: readonly PropertyCondition[],
): boolean {
  const held = new Map(Object.entries(properties).map(([key, value]) => [foldKey(key), value]))
  return conditions.every(({ key, test }) => passes(held.get(foldKey(key)), test))
}

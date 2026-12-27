import { foldKey } from '../markdown/keys'
import { isScalar, type Scalar } from './properties'
import { relationTarget } from './tag-type'

/** What a search asks of the values in a note's frontmatter. */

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

/** The day or month a date starts with. */
const DATE_RE = /^\d{4}-\d{2}/

/** Whether `value` is past `bound` (1), short of it (-1), or as far as `bound` goes (0); null when they don't compare. */
function compare(value: Scalar, bound: Scalar): number | null {
  const text = String(value)
  // A day may be a link to its daily note.
  const held = relationTarget(text) === null ? text : lastName(text)
  const end = String(bound).trim()
  if (end !== '' && !Number.isNaN(Number(end))) {
    const difference = Number.parseFloat(held) - Number(end)
    return Number.isNaN(difference) ? null : Math.sign(difference)
  }
  if (DATE_RE.test(end) && !DATE_RE.test(held)) {
    return null
  }
  // A day stands for all of its hours.
  const start = held.slice(0, end.length)
  return start === end ? 0 : start < end ? -1 : 1
}

function passes(held: unknown, test: PropertyTest): boolean {
  const values = (Array.isArray(held) ? held : [held])
    .filter(isScalar)
    .filter((value) => value !== '')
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

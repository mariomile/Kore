import { Document, isMap, isNode, isScalar, type Pair, YAMLMap } from 'yaml'

/**
 * Changing keys of a YAML mapping in its text. Writing the parsed document out
 * again would restyle all of it: `0551` becomes `551`, a long line is folded.
 */

/** `doc` as YAML lines, the last one ended too. */
export function yamlLines(doc: Document, lineEnd: string): string {
  const text = String(doc)
  return (text.endsWith('\n') ? text : `${text}\n`).replaceAll('\n', lineEnd)
}

/** Where a key's lines are in the block. */
interface KeyLines {
  readonly pair: Pair
  readonly start: number
  readonly end: number
}

/**
 * The lines of each top-level key of `doc`, parsed from `raw`, in `block`, the
 * same text with its last line ended; null when the keys don't each start a
 * line of their own (`{ a: 1, b: 2 }`).
 */
function keyLines(
  doc: Document,
  raw: string,
  block: string,
): ReadonlyMap<unknown, KeyLines> | null {
  if (doc.contents !== null && (!isMap(doc.contents) || doc.contents.flow === true)) {
    return null
  }
  const lines = new Map<unknown, KeyLines>()
  for (const pair of doc.contents?.items ?? []) {
    const start = isScalar(pair.key) ? pair.key.range?.[0] : undefined
    if (!isScalar(pair.key) || start === undefined || (start > 0 && block[start - 1] !== '\n')) {
      return null
    }
    const valueEnd = (isNode(pair.value) ? pair.value.range?.[1] : null) ?? start
    // A list or a block of text ends with its last line; any other value inside one.
    const isWhole = valueEnd < raw.length && block[valueEnd - 1] === '\n'
    const nextLine = block.indexOf('\n', valueEnd) + 1
    const end = isWhole ? valueEnd : nextLine === 0 ? block.length : nextLine
    lines.set(pair.key.value, { pair, start, end })
  }
  return lines
}

/**
 * The lines of the YAML mapping `raw`, which `doc` was parsed from, with
 * `changed` applied (`undefined` takes a key away) and every other line as it
 * was; '' when no key is left. Changes `doc` as well.
 */
export function withChanges(
  doc: Document,
  raw: string,
  changed: readonly (readonly [key: string, value: unknown])[],
  lineEnd: string,
): string {
  const block = raw === '' ? '' : `${raw}${lineEnd}`
  const lines = keyLines(doc, raw, block)
  for (const [key, value] of changed) {
    if (value === undefined) {
      doc.delete(key)
    } else {
      doc.set(key, value)
    }
  }
  if (lines === null) {
    const isEmpty = isMap(doc.contents) && doc.contents.items.length === 0
    return isEmpty && doc.commentBefore == null && doc.comment == null
      ? ''
      : yamlLines(doc, lineEnd)
  }
  const added = changed.filter(([key, value]) => !lines.has(key) && value !== undefined)
  const edits = changed
    .flatMap(([key, value]) => {
      const at = lines.get(key)
      return at === undefined ? [] : [{ ...at, isKept: value !== undefined }]
    })
    .toSorted((left, right) => right.start - left.start)
  let text = block
  for (const { pair, start, end, isKept } of edits) {
    text = `${text.slice(0, start)}${isKept ? pairLines(doc, pair, lineEnd) : ''}${text.slice(end)}`
  }
  return added.length === 0
    ? text
    : `${text}${yamlLines(new Document(Object.fromEntries(added)), lineEnd)}`
}

/** The lines of one key of `doc`, without the comment above it, which keeps its own. */
function pairLines(doc: Document, pair: Pair, lineEnd: string): string {
  if (isNode(pair.key)) {
    pair.key.commentBefore = null
    pair.key.spaceBefore = false
  }
  const alone = new Document()
  const map = new YAMLMap(doc.schema)
  map.items.push(pair)
  alone.contents = map
  return yamlLines(alone, lineEnd)
}

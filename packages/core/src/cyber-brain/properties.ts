/**
 * The one-line YAML values the kit writes and reads, line by line. Mirrors
 * `cyber-brain/scripts/core.mjs`: a stray colon in a description, which a YAML
 * parser refuses with all the rest, still leaves the other keys readable.
 */
import { collapseOneLine } from './format'

/** What a one-line value says: its quotes, or the comment after it, taken off. */
function scalarText(value: string): string {
  const text = value.trim()
  const double = /^"((?:[^"\\]|\\.)*)"\s*(?:#.*)?$/.exec(text)?.[1]
  if (double !== undefined) {
    return double.replaceAll(/\\(["\\])/g, '$1')
  }
  const single = /^'((?:[^']|'')*)'\s*(?:#.*)?$/.exec(text)?.[1]
  return single === undefined ? text.replace(/(?:^|\s+)#.*$/, '') : single.replaceAll("''", "'")
}

/** `text` as a YAML value on one line, in quotes. */
export function yamlQuote(text: string): string {
  return `"${collapseOneLine(text).replaceAll(/(["\\])/g, String.raw`\$1`)}"`
}

/** `text` as a YAML value on one line, in quotes when it would read as something else. */
export function yamlText(text: string): string {
  const line = collapseOneLine(text)
  const isPlain =
    /^[\p{L}\p{N}(]/u.test(line) && !/:(?:\s|$)|\s#|^(?:true|false|null|[\d.,:_-]+)$/i.test(line)
  return isPlain ? line : yamlQuote(line)
}

/** The top keys of a frontmatter block, each with its text; a list as its items with commas between. */
export function readProperties(raw: string | null): ReadonlyMap<string, string> {
  const texts = new Map<string, string>()
  const lists = new Map<string, string[]>()
  let current: string | null = null
  for (const line of (raw ?? '').split(/\r?\n/)) {
    const [, key, value = ''] = /^([\w"'.-]+)[ \t]*:\s*(.*)$/.exec(line) ?? []
    const [, item] = /^\s+-\s+(.*)$/.exec(line) ?? []
    if (key !== undefined) {
      current = key.replaceAll(/^["']|["']$/g, '')
      texts.set(current, collapseOneLine(scalarText(value)))
      lists.delete(current)
    } else if (item !== undefined && current !== null) {
      const items = [...(lists.get(current) ?? []), scalarText(item)]
      lists.set(current, items)
      texts.set(current, collapseOneLine(items.join(',')))
    }
  }
  return texts
}

import { splitFrontmatter } from './frontmatter'
import { withoutBlockIds } from './block-ids'
import { plainInline } from './sub-page'

/**
 * A note's latest decision, for the Details panel: the last entry under its
 * last "Decisions" heading. People (and agents) append decisions at the end of
 * that section, so the last list item, or the last paragraph when the section
 * is prose, is the newest one. A note without such a heading has none, and the
 * panel shows nothing rather than guessing.
 */

const DECISION_HEADING = /^#{1,6}\s+(?:.*\b)?(?:decisions?|decisioni|decisione|decided)\b/i
const HEADING = /^(#{1,6})\s/
const FENCE = /^\s*(?:```|~~~)/
const LIST_ITEM = /^(\s*)(?:[-+*]|\d+[.)])\s+(?:\[[ x]\]\s+)?(.*)$/i

/** Longest decision the panel quotes; the note itself holds the rest. */
const MAX_LENGTH = 220

export function latestDecision(markdown: string): string | null {
  const lines = withoutBlockIds(splitFrontmatter(markdown).body).split('\n')
  const section = lastDecisionSection(lines)
  if (section === null) {
    return null
  }
  const entry = lastEntry(section)
  if (entry === null) {
    return null
  }
  const text = plainInline(entry)
  if (text === '') {
    return null
  }
  return text.length <= MAX_LENGTH ? text : `${text.slice(0, MAX_LENGTH).trimEnd()}…`
}

/** The lines under the last decision heading, up to the next heading of its level or above. */
function lastDecisionSection(lines: readonly string[]): string[] | null {
  let found: string[] | null = null
  let level = 0
  let inFence = false
  for (const line of lines) {
    if (FENCE.test(line)) {
      inFence = !inFence
    }
    const heading = inFence ? null : HEADING.exec(line)
    if (heading !== null) {
      const depth = heading[1]!.length
      if (DECISION_HEADING.test(line)) {
        found = []
        level = depth
        continue
      }
      if (found !== null && depth <= level) {
        level = 0
      }
    }
    if (found !== null && level > 0) {
      found.push(line)
    }
  }
  return found
}

/** The section's newest entry: its last top-level list item, else its last paragraph. */
function lastEntry(section: readonly string[]): string | null {
  let lastItem: string | null = null
  let itemIndent = Infinity
  for (const line of section) {
    const item = LIST_ITEM.exec(line)
    if (item === null) {
      continue
    }
    const indent = item[1]!.length
    if (indent <= itemIndent) {
      itemIndent = indent
      lastItem = item[2]!.trim()
    }
  }
  if (lastItem !== null && lastItem !== '') {
    return lastItem
  }
  const paragraphs = section
    .map((line) => (HEADING.test(line) ? '' : line))
    .join('\n')
    .split(/\n\s*\n/)
    .map((block) => block.replaceAll(/\s*\n\s*/g, ' ').trim())
    .filter((block) => block !== '' && !FENCE.test(block))
  return paragraphs.at(-1) ?? null
}

/**
 * The notes of a memory, read: episodes, decisions and who the user is (SPEC
 * 4.2, 4.3, 4.6). Mirrors `cyber-brain/scripts/core.mjs`.
 */
import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'
import { collapseOneLine } from './format'
import { readProperties } from './properties'

/** A note as the memory reads it. */
export interface MemoryNote {
  readonly path: string
  readonly text: string
}

/** What an agent did in one working session. */
export interface EpisodeNote {
  readonly path: string
  readonly agent: string
  readonly date: string
  /** When it ended, or its day. */
  readonly ended: string
  readonly title: string
  readonly summary: string
  /** What it left to do. */
  readonly next: readonly string[]
  readonly body: string
}

/** A decision, or one proposed. */
export interface DecisionNote {
  readonly path: string
  readonly date: string
  readonly title: string
  readonly description: string
  /** As the note says: `accepted`, `proposed`, `superseded`; '' when it doesn't. */
  readonly status: string
  readonly supersededBy: string
}

/** The name `[[…]]` calls a note by. */
export function noteName(path: string): string {
  return path.replace(/^.*\//, '').replace(/\.md$/, '')
}

interface OpenNote {
  /** What a property says, '' when it isn't there. */
  readonly textOf: (key: string) => string
  readonly body: string
  readonly title: string
}

function open(source: string): OpenNote {
  const { raw, body } = splitFrontmatter(source)
  const properties = readProperties(raw)
  const textOf = (key: string): string => properties.get(key) ?? ''
  const heading = body.split(/\r?\n/).find((line) => line.startsWith('# '))
  return { textOf, body, title: collapseOneLine(heading?.slice(2) ?? '') || textOf('description') }
}

/** Whether a note is marked private: no brief may hold any of it. */
export function isPrivateText(text: string): boolean {
  const { raw } = splitFrontmatter(text)
  // Most notes don't say, and reading YAML takes time. With an escape in it a word may be any.
  return raw !== null && /private|\\/i.test(raw) && parseFrontmatter(raw).data.private
}

/** The episode in a note, or null when it isn't one. */
export function parseEpisodeNote({ path, text }: MemoryNote): EpisodeNote | null {
  const { textOf, body, title } = open(text)
  if (textOf('type') !== 'episode') {
    return null
  }
  const lines = body.split(/\r?\n/)
  const rest = lines.slice(lines.findIndex((line) => line.startsWith('# ')) + 1)
  const sectionAt = rest.findIndex((line) => line.startsWith('## '))
  const summary = rest.slice(0, sectionAt < 0 ? rest.length : sectionAt).join(' ')
  const nextAt = rest.findIndex((line) => line.trim() === '## Next')
  const afterNext = nextAt < 0 ? [] : rest.slice(nextAt + 1)
  const endAt = afterNext.findIndex((line) => line.startsWith('## '))
  const date = textOf('date')
  return {
    path,
    agent: textOf('agent') || 'an agent',
    date,
    ended: textOf('ended') || date,
    title,
    summary: collapseOneLine(summary),
    next: afterNext
      .slice(0, endAt < 0 ? afterNext.length : endAt)
      .map((line) => collapseOneLine(/^\s*[-*]\s+(.*)$/.exec(line)?.[1] ?? ''))
      .filter(Boolean),
    body,
  }
}

/** The decision in a note. */
export function parseDecisionNote({ path, text }: MemoryNote): DecisionNote {
  const { textOf, title } = open(text)
  return {
    path,
    date: textOf('date') || (/^\d{4}-\d{2}-\d{2}/.exec(noteName(path))?.[0] ?? ''),
    title: title || noteName(path),
    description: textOf('description'),
    status: textOf('status'),
    supersededBy: textOf('superseded_by'),
  }
}

/** The text of an identity note without its frontmatter and title, line by line. */
export function identityLines(source: string): string[] {
  const body = splitFrontmatter(source).body.trim()
  return body
    .replace(/^# .*\r?\n?/, '')
    .split(/\r?\n/)
    .filter((line) => line.trim() !== '')
}

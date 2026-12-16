/**
 * The in-app changelog ("What's new"): turns the release-please
 * `CHANGELOG.md` the desktop app ships with into plain releases a person can
 * read, and decides when an update deserves an announcement.
 *
 * Only release-please entries (`## [0.188.0](…) (2026-12-10)`) are read: the
 * hand-written history below them is the upstream project's, not Kore's.
 */

/** What a release changed, in the order the list shows the groups. */
export type ChangelogGroupKind = 'new' | 'faster' | 'fixed'

export interface ChangelogGroup {
  kind: ChangelogGroupKind
  /** One plain sentence per change, links and commit codes removed. */
  items: string[]
}

export interface ChangelogRelease {
  /** `0.188.0` */
  version: string
  /** The release day as `YYYY-MM-DD`, or null when the heading has none. */
  date: string | null
  /** Non-empty groups only, ordered new, faster, fixed. */
  groups: ChangelogGroup[]
}

const RELEASE_HEADING = /^## \[(\d+\.\d+\.\d+)\]\([^)]*\)(?: \((\d{4}-\d{2}-\d{2})\))?\s*$/
const GROUP_HEADING = /^### (.+?)\s*$/
const ITEM = /^[*-] (.+)$/

/** release-please section titles → the group a person reads. Others are skipped. */
const GROUP_KINDS: Readonly<Record<string, ChangelogGroupKind>> = {
  Features: 'new',
  'Performance Improvements': 'faster',
  'Bug Fixes': 'fixed',
}

const GROUP_ORDER: readonly ChangelogGroupKind[] = ['new', 'faster', 'fixed']

/**
 * A changelog bullet as a sentence: drops the `**scope:**` prefix, the
 * trailing `([#914](…))` / `([4175bd7](…))` references, and the remaining
 * Markdown link and code syntax, then capitalises the first letter.
 */
export function changelogItemText(raw: string): string {
  const text = raw
    .replace(/^\*\*[^*]+:\*\*\s*/, '')
    .replace(/(?:\s*\(\[[^\]]+\]\([^)]*\)\))+\s*$/, '')
    .replaceAll(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replaceAll(/`([^`]+)`/g, '$1')
    .trim()
  return text.charAt(0).toUpperCase() + text.slice(1)
}

/** Parses the changelog into releases, newest first, as the file lists them. */
export function parseChangelog(markdown: string): ChangelogRelease[] {
  const releases: ChangelogRelease[] = []
  let release: {
    version: string
    date: string | null
    items: Map<ChangelogGroupKind, string[]>
  } | null = null
  let group: ChangelogGroupKind | null = null

  const close = (): void => {
    if (release === null) {
      return
    }
    const { version, date, items } = release
    const groups = GROUP_ORDER.flatMap((kind) => {
      const list = items.get(kind)
      return list === undefined || list.length === 0 ? [] : [{ kind, items: list }]
    })
    if (groups.length > 0) {
      releases.push({ version, date, groups })
    }
    release = null
  }

  for (const line of markdown.split('\n')) {
    if (line.startsWith('## ')) {
      close()
      group = null
      const heading = RELEASE_HEADING.exec(line)
      if (heading !== null) {
        release = { version: heading[1] ?? '', date: heading[2] ?? null, items: new Map() }
      }
      continue
    }
    if (release === null) {
      continue
    }
    const groupHeading = GROUP_HEADING.exec(line)
    if (groupHeading !== null) {
      group = GROUP_KINDS[groupHeading[1] ?? ''] ?? null
      continue
    }
    const item = ITEM.exec(line)
    if (item !== null && group !== null) {
      const text = changelogItemText(item[1] ?? '')
      if (text !== '') {
        const list = release.items.get(group) ?? []
        list.push(text)
        release.items.set(group, list)
      }
    }
  }
  close()
  return releases
}

/** Numeric `major.minor.patch` comparison; prerelease and build tags are ignored. */
export function compareVersions(a: string, b: string): number {
  const parts = (version: string): number[] =>
    version
      .replace(/[-+].*$/, '')
      .split('.')
      .map((part) => Number.parseInt(part, 10) || 0)
  const left = parts(a)
  const right = parts(b)
  for (let index = 0; index < Math.max(left.length, right.length); index++) {
    const difference = (left[index] ?? 0) - (right[index] ?? 0)
    if (difference !== 0) {
      return Math.sign(difference)
    }
  }
  return 0
}

/**
 * Whether launching `current` after last seeing `lastSeen` is an update worth
 * announcing. A first launch (nothing seen yet) is not: a new install has
 * nothing to compare against.
 */
export function isUpdateSince(lastSeen: string | null, current: string): lastSeen is string {
  return lastSeen !== null && compareVersions(current, lastSeen) > 0
}

/** The releases newer than `lastSeen`, up to and including `current`. */
export function releasesSince(
  releases: readonly ChangelogRelease[],
  lastSeen: string,
  current: string,
): ChangelogRelease[] {
  return releases.filter(
    (release) =>
      compareVersions(release.version, lastSeen) > 0 &&
      compareVersions(release.version, current) <= 0,
  )
}

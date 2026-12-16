import type { ReactElement } from 'react'
import { versionWriterLabel, type CloudNoteVersion, type VersionWriter } from '@kore/core'
import { AgentAvatar } from '@/components/agent-presence/agent-avatar'
import { Cloud, Laptop, Smartphone, Tablet } from '@/components/icons'
import { formatRecencyLabel, formatTimeOfDay, type DateTimePrefs } from '@/lib/dates'
import { cn } from '@/lib/utils'

/**
 * A note's versions as one list, grouped by day, newest first (Mario,
 * 2026-12-13): who wrote each (this Mac, an iPhone, an agent), what it
 * changed, and when. The Mac's rail and the iPhone's Versions sheet both
 * draw it; `size` only scales the rows to the touch target.
 */

/** The round tile naming who wrote a version: the device's glyph, or the agent's logo. */
export function VersionWriterIcon({
  writer,
  className,
}: {
  writer: VersionWriter
  className?: string | undefined
}): ReactElement {
  if (writer.kind === 'agent') {
    return (
      <AgentAvatar
        agent={writer.name}
        size="md"
        working={false}
        {...(className === undefined ? {} : { className })}
      />
    )
  }
  const Glyph =
    writer.kind === 'unknown'
      ? Cloud
      : writer.device === 'mac'
        ? Laptop
        : writer.device === 'ipad'
          ? Tablet
          : Smartphone
  return (
    <span
      aria-hidden
      className={cn(
        'flex size-7 shrink-0 items-center justify-center rounded-full bg-surface-hover text-text-secondary',
        className,
      )}
    >
      <Glyph className="size-4" />
    </span>
  )
}

/** "+2 −1 lines", "Created", an agent's reason in quotes, "Restored a version". */
export function versionSummary(version: CloudNoteVersion): string {
  if (version.why !== null) {
    return version.why.startsWith('Restored ') ? 'Restored a version' : `“${version.why}”`
  }
  if (version.change === 'created') {
    return 'Created'
  }
  if (version.change === null) {
    return 'Earliest kept'
  }
  const { added, removed } = version.change
  const parts = [added > 0 ? `+${added}` : null, removed > 0 ? `−${removed}` : null].filter(
    (part) => part !== null,
  )
  if (parts.length === 0) {
    return 'Properties changed'
  }
  return `${parts.join(' ')} ${added + removed === 1 ? 'line' : 'lines'}`
}

/** "Today 14:32", "Yesterday 18:47", "Dec 9 10:05": a version's moment in one phrase. */
export function versionMoment(version: CloudNoteVersion, prefs: DateTimePrefs): string {
  const at = new Date(version.writtenAt)
  return `${dayLabel(at, prefs)} ${formatTimeOfDay(at, prefs.timeFormat)}`
}

function dayLabel(at: Date, prefs: DateTimePrefs): string {
  const recency = formatRecencyLabel(at.getTime(), prefs)
  return at.toDateString() === new Date().toDateString() ? 'Today' : recency
}

interface DayGroup {
  label: string
  rows: { version: CloudNoteVersion; index: number }[]
}

/** The versions by day; the current text always heads Today. */
function groupByDay(versions: readonly CloudNoteVersion[], prefs: DateTimePrefs): DayGroup[] {
  const groups: DayGroup[] = []
  for (const [index, version] of versions.entries()) {
    const label = version.id === null ? 'Today' : dayLabel(new Date(version.writtenAt), prefs)
    const last = groups.at(-1)
    if (last?.label === label) {
      last.rows.push({ version, index })
    } else {
      groups.push({ label, rows: [{ version, index }] })
    }
  }
  return groups
}

export function VersionsList({
  versions,
  selected,
  onSelect,
  prefs,
  size = 'rail',
}: {
  versions: readonly CloudNoteVersion[]
  /** The index of the version being looked at; 0 (the current text) when none. */
  selected: number
  onSelect: (index: number) => void
  prefs: DateTimePrefs
  size?: 'rail' | 'sheet'
}): ReactElement {
  const sheet = size === 'sheet'
  return (
    <div className="flex flex-col gap-3">
      {groupByDay(versions, prefs).map((group) => (
        <section key={`${group.label}-${group.rows[0]?.index}`} aria-label={group.label}>
          <h3 className={cn('px-3 pb-1 text-text-muted', sheet ? 'text-sm' : 'text-xs')}>
            {group.label}
          </h3>
          <ol className="flex flex-col gap-0.5">
            {group.rows.map(({ version, index }) => (
              <li key={version.id ?? 'current'}>
                <button
                  type="button"
                  aria-current={index === selected ? 'true' : undefined}
                  onClick={() => onSelect(index)}
                  className={cn(
                    'flex w-full items-center gap-3 rounded-lg px-3 text-left transition-colors duration-100',
                    sheet ? 'min-h-16 py-2.5' : 'min-h-12 py-2',
                    index === selected ? 'bg-surface-hover' : 'hover:bg-surface-hover/60',
                  )}
                >
                  <VersionWriterIcon
                    writer={version.writer}
                    className={index === selected ? 'bg-surface' : ''}
                  />
                  <span className="flex min-w-0 flex-1 flex-col">
                    <span
                      className={cn(
                        'truncate font-medium text-text',
                        sheet ? 'text-base' : 'text-sm',
                      )}
                    >
                      {versionWriterLabel(version.writer)}
                    </span>
                    <span className={cn('truncate text-text-muted', sheet ? 'text-sm' : 'text-xs')}>
                      {versionSummary(version)}
                    </span>
                  </span>
                  <span
                    className={cn(
                      'shrink-0 tabular-nums text-text-muted',
                      sheet ? 'text-sm' : 'text-xs',
                    )}
                  >
                    {version.id === null
                      ? 'Now'
                      : formatTimeOfDay(new Date(version.writtenAt), prefs.timeFormat)}
                  </span>
                </button>
              </li>
            ))}
          </ol>
        </section>
      ))}
    </div>
  )
}

/** What the list's foot promises. */
export const VERSIONS_PROMISE =
  'Kore Cloud keeps every version for 12 months. Restoring makes a new version, so nothing is ever lost.'

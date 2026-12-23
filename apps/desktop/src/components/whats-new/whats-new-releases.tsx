import { useEffect, useState, type ReactElement } from 'react'
import {
  releasesSince,
  type ChangelogGroupKind,
  type ChangelogRelease,
  type DateFormat,
} from '@kore/core'
import { APP_NAME } from '@/lib/app-name'
import { Bolt, Check, Sparkles, Spinner, type Icon } from '@/components/icons'
import { EmptyState } from '@/components/ui/empty-state'
import { loadChangelog } from '@/lib/changelog'
import { useAppVersion } from '@/hooks/use-app-version'
import { formatShortDate } from '@/lib/dates'
import { marketingVersion } from '@/lib/marketing-version'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'

/** Releases shown before "Show earlier versions", and how many each press adds. */
const PAGE = 8

const GROUP_LOOK: Record<ChangelogGroupKind, { label: string; icon: Icon }> = {
  new: { label: 'New', icon: Sparkles },
  faster: { label: 'Faster', icon: Bolt },
  fixed: { label: 'Fixed', icon: Check },
}

function useChangelog(): ChangelogRelease[] | null {
  const [releases, setReleases] = useState<ChangelogRelease[] | null>(null)
  useEffect(() => {
    let active = true
    loadChangelog()
      .then((loaded) => {
        if (active) {
          setReleases(loaded)
        }
      })
      .catch((cause: unknown) => {
        console.error('changelog failed to load:', cause)
        if (active) {
          setReleases([])
        }
      })
    return () => {
      active = false
    }
  }, [])
  return releases
}

interface WhatsNewReleasesProps {
  /** The running version, marked "Installed" and the newest release listed. */
  current: string | null
  /** The version before this update: releases after it open as "New in this update". */
  since: string | null
  /** The person's date setting, for each release's day. */
  dateFormat: DateFormat
  className?: string
}

/**
 * The body of "What's new", shared by the Mac dialog and the iPhone sheet:
 * one rounded card per release, newest first, its changes grouped as New,
 * Faster and Fixed. Opened from an update, the releases since the previous
 * version lead under their own heading and the rest wait behind a button.
 */
export function WhatsNewReleases({
  current,
  since,
  dateFormat,
  className,
}: WhatsNewReleasesProps): ReactElement {
  const releases = useChangelog()
  // How many releases before this update are listed; null until the person asks for more.
  const [restLimit, setRestLimit] = useState<number | null>(null)

  if (releases === null) {
    return (
      <div className="flex justify-center py-16" role="status" aria-label="Loading">
        <Spinner aria-hidden className="size-5 animate-spin text-text-muted" />
      </div>
    )
  }

  // Start at the running version; a build the changelog doesn't know (dev)
  // lists everything it has.
  const installedAt = releases.findIndex((release) => release.version === current)
  const published = installedAt === -1 ? releases : releases.slice(installedAt)
  if (published.length === 0) {
    return (
      <EmptyState
        icon={Sparkles}
        title="No release notes yet"
        description={`Changes show up here with the next version of ${APP_NAME}.`}
      />
    )
  }

  const fresh = since !== null && current !== null ? releasesSince(published, since, current) : []
  const rest = published.slice(fresh.length)
  const limit = restLimit ?? (fresh.length > 0 ? 0 : PAGE)
  const visibleRest = rest.slice(0, limit)
  const hidden = rest.length - visibleRest.length

  return (
    <div className={cn('flex flex-col gap-3', className)}>
      {fresh.length > 0 ? (
        <>
          <SectionLabel>New in this update</SectionLabel>
          {fresh.map((release) => (
            <ReleaseCard
              key={release.version}
              release={release}
              installed={release.version === current}
              dateFormat={dateFormat}
            />
          ))}
          {visibleRest.length > 0 ? <SectionLabel className="mt-4">Earlier</SectionLabel> : null}
        </>
      ) : null}
      {visibleRest.map((release) => (
        <ReleaseCard
          key={release.version}
          release={release}
          installed={release.version === current}
          dateFormat={dateFormat}
        />
      ))}
      {hidden > 0 ? (
        <button
          type="button"
          onClick={() => {
            setRestLimit(limit + PAGE * 2)
          }}
          className="mx-auto mt-2 flex h-9 items-center rounded-full bg-surface-sunken px-4 text-sm font-medium text-text-secondary transition-colors duration-150 ease-swift hover:bg-surface-hover hover:text-text active:bg-surface-active"
        >
          {visibleRest.length === 0 ? 'Show earlier versions' : 'Show more'}
        </button>
      ) : null}
    </div>
  )
}

/** {@link WhatsNewReleases} for the running app: its version and the person's date format. */
export function WhatsNewContent({ since }: { since: string | null }): ReactElement {
  const version = useAppVersion()
  const { settings } = useSettings()
  return (
    <WhatsNewReleases
      current={version === null ? null : marketingVersion(version)}
      since={since}
      dateFormat={settings.dateFormat}
    />
  )
}

function SectionLabel({
  children,
  className,
}: {
  children: string
  className?: string
}): ReactElement {
  return <h3 className={cn('text-[13px] font-semibold text-text', className)}>{children}</h3>
}

function ReleaseCard({
  release,
  installed,
  dateFormat,
}: {
  release: ChangelogRelease
  installed: boolean
  dateFormat: DateFormat
}): ReactElement {
  return (
    <article
      aria-label={`${APP_NAME} ${release.version}`}
      className="flex flex-col gap-4 rounded-2xl bg-surface-sunken px-4 py-3.5"
    >
      <header className="flex items-baseline gap-2">
        <span className="text-sm font-semibold text-text tabular-nums">{release.version}</span>
        {installed ? <span className="text-xs text-text-muted">Installed</span> : null}
        {release.date !== null ? (
          <span className="ml-auto text-xs text-text-muted tabular-nums">
            {formatShortDate(release.date, dateFormat)}
          </span>
        ) : null}
      </header>
      {release.groups.map((group) => {
        const look = GROUP_LOOK[group.kind]
        return (
          <section key={group.kind} aria-label={look.label} className="flex flex-col gap-1.5">
            <h4 className="flex items-center gap-1.5 text-xs font-medium text-text-muted">
              <look.icon aria-hidden className="size-3.5" />
              {look.label}
            </h4>
            <ul className="flex flex-col gap-1.5">
              {group.items.map((item) => (
                <li key={item} className="text-sm leading-snug text-text-secondary">
                  {item}
                </li>
              ))}
            </ul>
          </section>
        )
      })}
    </article>
  )
}

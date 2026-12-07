import { useState, type ReactElement } from 'react'
import type { SyncStorage, SyncStorageParts } from '@kore/core'
import { cn } from '@/lib/utils'

/** From here the meter turns amber and says the database is nearly full. */
const NEAR_FULL = 0.8

/** Cloudflare counts in binary units: its 500 MB cap is 500 × 1024². */
const MEGABYTE = 1024 * 1024
const GIGABYTE = 1024 * MEGABYTE

const megabytes = new Intl.NumberFormat(undefined, {
  style: 'unit',
  unit: 'megabyte',
  maximumFractionDigits: 0,
})
const gigabytes = new Intl.NumberFormat(undefined, {
  style: 'unit',
  unit: 'gigabyte',
  maximumFractionDigits: 1,
})

/** "42 MB" below a gigabyte, "1.2 GB" from there; never "0 MB" for a used part. */
function formatCloudBytes(value: number): string {
  return value >= GIGABYTE
    ? gigabytes.format(value / GIGABYTE)
    : megabytes.format(Math.max(1, Math.round(value / MEGABYTE)))
}

/** Midnight UTC, when Cloudflare's daily limits reset, in this device's clock. */
function dailyResetTime(now: number): string {
  const midnight = new Date(now)
  midnight.setUTCHours(24, 0, 0, 0)
  return new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' }).format(midnight)
}

/** The meter's parts, darkest first: one accent in three tones. */
const PARTS = [
  { key: 'notes', label: 'Notes', tone: 'bg-accent', full: 'bg-warning' },
  { key: 'history', label: 'History', tone: 'bg-accent/55', full: 'bg-warning/55' },
  { key: 'trash', label: 'Trash', tone: 'bg-accent/25', full: 'bg-warning/25' },
] as const satisfies readonly {
  key: keyof SyncStorageParts
  label: string
  tone: string
  full: string
}[]

/**
 * How much of Kore Cloud's database the vault uses against the cap of the
 * user's Cloudflare plan (500 MB free, 10 GB on Workers Paid, so it grows by
 * itself after an upgrade), split into notes, history and trash, amber near
 * the cap, and what a daily limit means (a pause, nothing lost or charged).
 */
export function SyncStorageMeter({ storage }: { storage: SyncStorage }): ReactElement {
  const [now] = useState(Date.now)
  const { usedBytes, limitBytes, parts } = storage
  const share = limitBytes > 0 ? Math.min(1, usedBytes / limitBytes) : 0
  const nearFull = share >= NEAR_FULL
  const segments =
    parts === undefined
      ? [{ key: 'used', tone: nearFull ? 'bg-warning' : 'bg-accent', bytes: usedBytes }]
      : PARTS.map((part) => ({
          key: part.key,
          tone: nearFull ? part.full : part.tone,
          bytes: parts[part.key],
        })).filter((part) => part.bytes > 0)
  const planLine =
    storage.plan === 'paid'
      ? 'Workers Paid on your Cloudflare.'
      : `${nearFull ? 'Almost full.' : 'Free on your Cloudflare.'} Upgrade to Workers Paid and the limit grows to 10 GB by itself.`
  return (
    <div className="flex flex-col gap-2.5">
      <div className="flex items-baseline justify-between text-sm">
        <span className="text-text">Space used</span>
        <span className={cn('text-xs tabular-nums', nearFull ? 'text-warning' : 'text-text-muted')}>
          {formatCloudBytes(usedBytes)} of {formatCloudBytes(limitBytes)}
        </span>
      </div>
      <div
        role="meter"
        aria-label="Space used"
        aria-valuemin={0}
        aria-valuemax={limitBytes}
        aria-valuenow={usedBytes}
        className="flex h-1.5 gap-0.5 overflow-hidden rounded-full bg-surface-active"
      >
        {segments.map((segment) => (
          <div
            key={segment.key}
            className={cn('h-full rounded-full', segment.tone)}
            style={{ width: `${Math.max((segment.bytes / limitBytes) * 100, 1.5)}%` }}
          />
        ))}
      </div>
      {parts !== undefined ? (
        <ul className="flex flex-wrap gap-x-4 gap-y-1 text-xs text-text-muted">
          {PARTS.map((part) => (
            <li key={part.key} className="flex items-center gap-1.5">
              <span
                aria-hidden
                className={cn('size-2 rounded-full', nearFull ? part.full : part.tone)}
              />
              <span>{part.label}</span>
              <span className="text-text tabular-nums">
                {parts[part.key] > 0 ? formatCloudBytes(parts[part.key]) : 'empty'}
              </span>
            </li>
          ))}
        </ul>
      ) : null}
      <p className="text-xs text-pretty text-text-muted">
        {planLine} PDFs and images aren't on Kore Cloud yet, so they don't count. A busy day can
        pause sync until {dailyResetTime(now)}, nothing is lost or charged.
      </p>
    </div>
  )
}

import { useEffect, useState, type ReactElement } from 'react'
import { siIcloud } from 'simple-icons'
import { encode } from 'uqr'
import {
  errorMessage,
  type PairingCode,
  type SyncDevice,
  type SyncOverviewStatus,
  type SyncPrimary,
  type SyncStorage,
} from '@kore/core'
import {
  AlertTriangle,
  Check,
  CheckCircle,
  Cloud,
  CloudOff,
  GithubMark,
  Monitor,
  Phone,
  Plus,
  Refresh,
  type Icon,
} from '@/components/icons'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { formatAgo } from '@/lib/relative-time'
import { cn } from '@/lib/utils'
import { CopyButton } from './copy-button'
import { BrandMark } from './provider-brands'

/**
 * The pieces of Settings → Sync that read {@link SyncControls}: a status
 * hero, the "Sync with" choice, the device list and the space meter. They
 * carry no card chrome, so the Mac page and the iPhone page wrap the same
 * pieces in their own section idiom.
 */

const METHOD_NAMES: Record<Exclude<SyncPrimary, 'off'>, string> = {
  'kore-cloud': 'Kore Cloud',
  github: 'GitHub',
  icloud: 'iCloud Drive',
}

interface Tone {
  icon: Icon
  ink: string
  wash: string
}

const TONES: Record<SyncOverviewStatus['state'] | 'on' | 'off', Tone> = {
  'in-sync': { icon: CheckCircle, ink: 'text-success', wash: 'bg-success-soft' },
  syncing: { icon: Refresh, ink: 'text-info', wash: 'bg-info-soft' },
  offline: { icon: CloudOff, ink: 'text-text-secondary', wash: 'bg-surface-active' },
  paused: { icon: AlertTriangle, ink: 'text-warning', wash: 'bg-warning-soft' },
  error: { icon: AlertTriangle, ink: 'text-danger', wash: 'bg-danger-soft' },
  // Set up, with no state read yet: claim nothing.
  on: { icon: Cloud, ink: 'text-text-secondary', wash: 'bg-surface-active' },
  off: { icon: CloudOff, ink: 'text-text-secondary', wash: 'bg-surface-active' },
}

const HEADLINES: Record<SyncOverviewStatus['state'], string> = {
  'in-sync': 'Everything is in sync',
  syncing: 'Syncing…',
  offline: 'Offline for now',
  paused: 'Sync is paused',
  error: 'Sync needs a look',
}

const count = new Intl.NumberFormat()

/** The words under the headline: what carries the vault, and the state's detail. */
function statusDetail(
  primary: SyncPrimary,
  status: SyncOverviewStatus | null,
  now: number,
): string {
  if (primary === 'off') {
    return 'Your notes stay on this device. Pick a way to sync below.'
  }
  const method = METHOD_NAMES[primary]
  if (status === null) {
    return `With ${method}`
  }
  if (status.pausedDeletion !== undefined) {
    const { deleted, tracked } = status.pausedDeletion
    return `Kore stopped before deleting ${count.format(deleted)} of ${count.format(tracked)} notes. Nothing has been deleted.`
  }
  if (status.message !== undefined) {
    return status.message
  }
  return status.lastChangeAt === null
    ? `With ${method}`
    : `With ${method} · last change ${formatAgo(status.lastChangeAt, now)}`
}

/** The page's first line: one round state icon, a headline, and what it means. */
export function SyncStatusHero({
  primary,
  status,
  onConfirmDeletions,
}: {
  primary: SyncPrimary
  status: SyncOverviewStatus | null
  onConfirmDeletions: () => void
}): ReactElement {
  // Read once per mount: "2 minutes ago" needs no ticking clock here.
  const [now] = useState(Date.now)
  const state = primary === 'off' ? 'off' : (status?.state ?? 'on')
  const tone = TONES[state]
  const ToneIcon = tone.icon
  const headline =
    primary === 'off' ? 'Sync is off' : status === null ? 'Sync is on' : HEADLINES[status.state]
  return (
    <div className="flex items-start gap-3.5" role="status" aria-live="polite">
      <span
        className={cn(
          'flex size-11 shrink-0 items-center justify-center rounded-full',
          tone.wash,
          tone.ink,
        )}
      >
        <ToneIcon
          aria-hidden
          className={cn('size-5.5', state === 'syncing' && 'motion-safe:animate-spin')}
        />
      </span>
      <div className="flex min-w-0 flex-1 flex-col gap-0.5 pt-0.5">
        <span className="text-[15px] font-semibold text-text">{headline}</span>
        <span className="text-sm text-pretty text-text-secondary">
          {statusDetail(primary, status, now)}
        </span>
        {status?.pausedDeletion !== undefined ? (
          <div className="mt-2">
            <Button size="sm" variant="destructive" onClick={onConfirmDeletions}>
              Delete them anyway
            </Button>
          </div>
        ) : null}
      </div>
    </div>
  )
}

interface Method {
  id: Exclude<SyncPrimary, 'off'>
  note: string
  mark: ReactElement
}

const METHODS: readonly Method[] = [
  {
    id: 'kore-cloud',
    note: 'Instant',
    mark: <Cloud aria-hidden className="size-5" />,
  },
  {
    id: 'github',
    note: 'Your own repo',
    mark: <GithubMark aria-hidden className="size-5" />,
  },
  { id: 'icloud', note: 'Apple only', mark: <BrandMark path={siIcloud.path} /> },
]

/**
 * "Sync with": one tile per way to carry the vault, logo first. The active
 * one carries the accent and a check; another opens its setup.
 */
export function SyncMethodTiles({
  primary,
  onPick,
  canPick = () => true,
}: {
  primary: SyncPrimary
  onPick: (method: Exclude<SyncPrimary, 'off'>) => void
  /** Whether this device can set a method up; one it can't is shown, not pressable. */
  canPick?: (method: Exclude<SyncPrimary, 'off'>) => boolean
}): ReactElement {
  return (
    <div className="flex flex-col gap-2">
      <span className="text-[13px] font-medium text-text-muted">Sync with</span>
      <div className="grid grid-cols-3 gap-2">
        {METHODS.map((method) => {
          const active = method.id === primary
          return (
            <button
              key={method.id}
              type="button"
              aria-pressed={active}
              disabled={!active && !canPick(method.id)}
              onClick={() => onPick(method.id)}
              className={cn(
                'relative flex min-h-11 flex-col items-start gap-2.5 rounded-xl p-3 text-left transition-colors',
                'focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus-ring',
                active
                  ? 'bg-accent-soft text-accent-soft-text'
                  : 'bg-surface text-text enabled:hover:bg-surface-hover enabled:active:bg-surface-active',
              )}
            >
              <span
                className={cn(
                  'flex size-9 items-center justify-center rounded-full',
                  active ? 'bg-accent text-text-on-brand' : 'bg-surface-active text-text',
                )}
              >
                {method.mark}
              </span>
              <span className="flex flex-col">
                <span className="text-sm font-semibold">{METHOD_NAMES[method.id]}</span>
                <span className={cn('text-xs', active ? 'opacity-80' : 'text-text-muted')}>
                  {active ? 'On' : method.note}
                </span>
              </span>
              {active ? (
                <Check aria-hidden className="absolute top-3 right-3 size-4 text-accent" />
              ) : null}
            </button>
          )
        })}
      </div>
    </div>
  )
}

/** Every device that syncs, each with its icon; with `onAdd`, an Add iPhone row. */
export function SyncDeviceList({
  devices,
  onAdd,
}: {
  devices: readonly SyncDevice[]
  onAdd?: () => void
}): ReactElement {
  const [now] = useState(Date.now)
  return (
    <div className="flex flex-col gap-1">
      {devices.map((device) => {
        const DeviceIcon = device.kind === 'mac' ? Monitor : Phone
        return (
          <div key={device.id ?? 'this-mac'} className="flex min-h-11 items-center gap-3">
            <span className="flex size-9 shrink-0 items-center justify-center rounded-full bg-surface-active text-text-secondary">
              <DeviceIcon aria-hidden className="size-4.5" />
            </span>
            <span className="min-w-0 flex-1 truncate text-sm text-text">{device.name}</span>
            <span className="shrink-0 text-xs text-text-muted">
              {device.isThisDevice ? 'This device' : `Seen ${formatAgo(device.lastSeenAt, now)}`}
            </span>
          </div>
        )
      })}
      {onAdd !== undefined ? (
        <button
          type="button"
          onClick={onAdd}
          className="flex min-h-11 items-center gap-3 rounded-lg text-left text-sm font-medium text-accent transition-colors hover:text-accent-hover"
        >
          <span className="flex size-9 shrink-0 items-center justify-center rounded-full bg-accent-soft">
            <Plus aria-hidden className="size-4.5" />
          </span>
          Add iPhone
        </button>
      ) : null}
    </div>
  )
}

const bytes = new Intl.NumberFormat(undefined, {
  style: 'unit',
  unit: 'megabyte',
  maximumFractionDigits: 0,
})

/** From here the meter turns amber and says the database is nearly full. */
const NEAR_FULL = 0.8

/** Cloudflare counts in binary megabytes: its 500 MB cap is 500 × 1024². */
const MEGABYTE = 1024 * 1024

/** Midnight UTC, when Cloudflare's daily limits reset, in this device's clock. */
function dailyResetTime(now: number): string {
  const midnight = new Date(now)
  midnight.setUTCHours(24, 0, 0, 0)
  return new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' }).format(midnight)
}

/**
 * How much of Kore Cloud's free database the vault uses, as a bar and in
 * megabytes, amber near the cap, and what a daily limit means (a pause until
 * the reset, nothing lost, nothing charged).
 */
export function SyncStorageMeter({ storage }: { storage: SyncStorage }): ReactElement {
  const [now] = useState(Date.now)
  const share = storage.limitBytes > 0 ? Math.min(1, storage.usedBytes / storage.limitBytes) : 0
  const nearFull = share >= NEAR_FULL
  const mb = (value: number): string => bytes.format(Math.max(1, Math.round(value / MEGABYTE)))
  return (
    <div className="flex flex-col gap-2">
      <div className="flex items-baseline justify-between text-sm">
        <span className="text-text">Space used</span>
        <span className={cn('text-xs tabular-nums', nearFull ? 'text-warning' : 'text-text-muted')}>
          {mb(storage.usedBytes)} of {mb(storage.limitBytes)}
        </span>
      </div>
      <div
        role="meter"
        aria-label="Space used"
        aria-valuemin={0}
        aria-valuemax={storage.limitBytes}
        aria-valuenow={storage.usedBytes}
        className="h-1.5 overflow-hidden rounded-full bg-surface-active"
      >
        <div
          className={cn('h-full rounded-full', nearFull ? 'bg-warning' : 'bg-accent')}
          style={{ width: `${Math.max(share * 100, 2)}%` }}
        />
      </div>
      <p className="text-xs text-pretty text-text-muted">
        {nearFull
          ? `Almost full. The free plan holds ${mb(storage.limitBytes)}. `
          : 'Free on your Cloudflare. '}
        On a busy day Cloudflare can pause sync until {dailyResetTime(now)}. Nothing is lost or
        charged, and sync picks up again by itself.
      </p>
    </div>
  )
}

/**
 * Add iPhone: a QR code the iPhone's camera opens in Kore, plus the same
 * link to copy (to AirDrop or paste). Asks for a fresh single-use code each
 * time it opens. Once `joined` names the device that came in, says so.
 */
export function AddDeviceDialog({
  open,
  onOpenChange,
  startPairing,
  joined,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
  startPairing: () => Promise<PairingCode>
  joined: SyncDevice | null
}): ReactElement {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-sm">
        <DialogHeader>
          <DialogTitle>
            {joined === null ? 'Add iPhone' : `${joined.name} is connected`}
          </DialogTitle>
          <DialogDescription>
            {joined === null
              ? 'Open the Camera on your iPhone and point it at the code. Kore opens and joins this vault.'
              : 'It syncs this vault through Kore Cloud from now on, within seconds of every change.'}
          </DialogDescription>
        </DialogHeader>
        {joined !== null ? (
          <>
            <div className="flex aspect-square w-full items-center justify-center rounded-2xl bg-success-soft text-success">
              <CheckCircle aria-hidden className="size-16" />
            </div>
            <Button className="self-end" onClick={() => onOpenChange(false)}>
              Done
            </Button>
          </>
        ) : open ? (
          <PairingCodeView startPairing={startPairing} />
        ) : null}
      </DialogContent>
    </Dialog>
  )
}

/** A QR code drawn as one path in currentColor. */
function QrCode({ payload }: { payload: string }): ReactElement {
  const { size, data } = encode(payload, { border: 0 })
  let d = ''
  for (const [y, row] of data.entries()) {
    for (const [x, on] of row.entries()) {
      if (on) {
        d += `M${x} ${y}h1v1h-1z`
      }
    }
  }
  return (
    <svg
      role="img"
      aria-label="QR code to add an iPhone"
      viewBox={`0 0 ${size} ${size}`}
      shapeRendering="crispEdges"
      className="size-full"
    >
      <path d={d} fill="currentColor" />
    </svg>
  )
}

type Pairing =
  | { kind: 'loading' }
  | { kind: 'ready'; code: PairingCode }
  | { kind: 'error'; message: string }

/** Asks for a fresh single-use code on mount and draws it; remounts with each open. */
function PairingCodeView({
  startPairing,
}: {
  startPairing: () => Promise<PairingCode>
}): ReactElement {
  const [pairing, setPairing] = useState<Pairing>({ kind: 'loading' })

  useEffect(() => {
    let cancelled = false
    startPairing().then(
      (code) => !cancelled && setPairing({ kind: 'ready', code }),
      (cause: unknown) => !cancelled && setPairing({ kind: 'error', message: errorMessage(cause) }),
    )
    return () => {
      cancelled = true
    }
  }, [startPairing])

  return (
    <>
      {/* Dark modules on a light tile in both themes, the way cameras read best. */}
      <div className="flex aspect-square w-full items-center justify-center rounded-2xl bg-surface p-5 text-text dark:bg-surface-inverse dark:text-text-on-inverse">
        {pairing.kind === 'ready' ? (
          <QrCode payload={pairing.code.payload} />
        ) : pairing.kind === 'error' ? (
          <p className="text-center text-sm text-pretty">{pairing.message}</p>
        ) : (
          <Refresh aria-hidden className="size-6 opacity-40 motion-safe:animate-spin" />
        )}
      </div>
      {pairing.kind === 'ready' ? (
        <div className="flex items-center justify-between gap-3">
          <p className="text-xs text-text-muted">
            Works once, until{' '}
            {new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit' }).format(
              pairing.code.expiresAt,
            )}
            .
          </p>
          <CopyButton
            text={pairing.code.payload}
            label="Copy link"
            onError={(message) => message !== null && setPairing({ kind: 'error', message })}
          />
        </div>
      ) : null}
    </>
  )
}

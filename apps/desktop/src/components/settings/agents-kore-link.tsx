import { useState, type ReactElement } from 'react'
import { Cloud } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { CopyButton } from './copy-button'
import type { KoreCloudConnection } from './use-kore-cloud-agents'

/** How many dots stand for the owner key on screen. */
const KEY_MASK = '•'.repeat(16)

interface AgentsKoreLinkProps {
  /** Kore Cloud's link and key: undefined while loading, null when this vault has none. */
  connection: KoreCloudConnection | null | undefined
  /** Where Kore Cloud is set up; absent on iPhone, which sets it up from the Mac. */
  onSetUp?: () => void
}

/**
 * The top of the Agents page: the one link every agent adds, and the key
 * Kore's approval page asks for. Any app that takes an MCP server by URL
 * needs only these two, so they stand above the list. The key shows where
 * this device holds it (the Mac that set Kore Cloud up); without Kore Cloud
 * the card offers to set it up. The page around it supplies the card.
 */
export function AgentsKoreLink({ connection, onSetUp }: AgentsKoreLinkProps): ReactElement | null {
  const [error, setError] = useState<string | null>(null)
  if (connection === undefined) {
    return null
  }
  return (
    <div className="flex flex-col gap-3 p-4">
      <div className="flex items-center gap-3">
        <span className="flex size-10 shrink-0 items-center justify-center rounded-full bg-accent-soft text-accent-soft-text">
          <Cloud aria-hidden className="size-5" />
        </span>
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="text-sm font-semibold text-text">Your Kore link</span>
          <span className="text-xs text-text-muted">
            {connection === null
              ? 'Comes with Kore Cloud, free in your own Cloudflare account'
              : 'Always on, even when your Mac is off'}
          </span>
        </span>
        {connection === null && onSetUp !== undefined ? (
          <Button size="xs" onClick={onSetUp}>
            Set up Kore Cloud
          </Button>
        ) : null}
      </div>
      {connection !== null ? (
        <>
          <Field label="Link" value={connection.url} mono>
            <CopyButton
              variant="default"
              text={connection.url}
              label="Copy link"
              onError={setError}
            />
          </Field>
          {connection.ownerKey !== null ? (
            <Field label="Key" value={KEY_MASK}>
              <CopyButton text={connection.ownerKey} label="Copy key" onError={setError} />
            </Field>
          ) : (
            <p className="px-1 text-xs text-text-muted">
              Paste the link in any app that supports MCP. Its sign-in asks for your key, which is
              in Kore on your Mac.
            </p>
          )}
        </>
      ) : onSetUp === undefined ? (
        <p className="px-1 text-xs text-text-muted">Set up Kore Cloud from Kore on your Mac.</p>
      ) : null}
      {error !== null ? <p className="px-1 text-xs text-destructive">{error}</p> : null}
    </div>
  )
}

function Field({
  label,
  value,
  mono = false,
  children,
}: {
  label: string
  value: string
  mono?: boolean
  children: ReactElement
}): ReactElement {
  return (
    <div className="flex min-h-9 items-center gap-3 rounded-lg bg-surface-sunken py-1 pr-1 pl-3">
      <span className="w-7 shrink-0 text-xs text-text-muted">{label}</span>
      <span
        className={
          mono
            ? 'min-w-0 flex-1 truncate font-mono text-xs text-text-secondary select-text'
            : 'min-w-0 flex-1 truncate text-xs tracking-widest text-text-secondary'
        }
      >
        {value}
      </span>
      {children}
    </div>
  )
}

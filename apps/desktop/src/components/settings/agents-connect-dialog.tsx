import { useState, type ReactElement, type ReactNode } from 'react'
import { buildCustomInstructions } from '@kore/core'
import { ExternalLink } from '@/components/icons'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { Spinner } from '@/components/ui/spinner'
import { openUrlSync } from '@/lib/open-url'
import { AgentMark, ConnectedPill, type WebAgentDestination } from './agent-destinations'
import { AgentsLocalApps } from './agents-local-apps'
import { CopyButton } from './copy-button'
import type { KoreCloudConnection } from './use-kore-cloud-agents'

/** What the dialog connects: one agent on the web, or the apps on this Mac. */
export type ConnectTarget = { kind: 'web'; agent: WebAgentDestination } | { kind: 'local' }

/**
 * Connecting one destination, in numbered steps with the button for each
 * step beside it. A web agent needs three things (Kore's link, its own
 * Connectors page, the owner key on Kore's approval page) and the dialog
 * says so the moment it shows up connected. Without Kore Cloud there is no
 * link to give, so it offers to set Kore Cloud up instead.
 */
export function AgentsConnectDialog({
  target,
  onOpenChange,
  connection,
  connected,
  cliPath,
  onSetUpCloud,
}: {
  target: ConnectTarget | null
  onOpenChange: (open: boolean) => void
  /** Kore Cloud's link and key; null when this vault has none. */
  connection: KoreCloudConnection | null | undefined
  /** Whether the target agent shows up on Kore Cloud; null while unknown. */
  connected: boolean | null
  cliPath: string | null
  onSetUpCloud: () => void
}): ReactElement {
  const name = target?.kind === 'web' ? target.agent.name : 'apps on this Mac'
  return (
    <Dialog open={target !== null} onOpenChange={onOpenChange}>
      <DialogContent className="w-120">
        <DialogHeader className="items-start gap-3">
          <AgentMark
            path={target?.kind === 'web' ? target.agent.path : null}
            local={target?.kind === 'local'}
          />
          <DialogTitle>Add Kore to {name}</DialogTitle>
          <DialogDescription>
            {target?.kind === 'local'
              ? 'They read and write your notes while this Mac is on. Private notes stay hidden.'
              : `${name} can search, read and write your notes, even when this Mac is off. Private notes never leave your devices.`}
          </DialogDescription>
        </DialogHeader>
        {target?.kind === 'local' ? (
          cliPath !== null ? (
            <AgentsLocalApps cliPath={cliPath} />
          ) : null
        ) : target?.kind === 'web' ? (
          connection == null ? (
            <NeedsKoreCloud agent={target.agent} onSetUp={onSetUpCloud} />
          ) : (
            <WebSteps
              agent={target.agent}
              connectorUrl={connection.url}
              ownerKey={connection.ownerKey}
              connected={connected}
            />
          )
        ) : null}
      </DialogContent>
    </Dialog>
  )
}

function NeedsKoreCloud({
  agent,
  onSetUp,
}: {
  agent: WebAgentDestination
  onSetUp: () => void
}): ReactElement {
  return (
    <div className="flex flex-col items-start gap-3 rounded-xl bg-surface-sunken p-3.5">
      <p className="text-sm text-text-secondary">
        {agent.name} reaches your notes through Kore Cloud. It runs free in your own Cloudflare
        account, and takes about two minutes to set up.
      </p>
      <Button size="sm" onClick={onSetUp}>
        Set up Kore Cloud
      </Button>
    </div>
  )
}

function WebSteps({
  agent,
  connectorUrl,
  ownerKey,
  connected,
}: {
  agent: WebAgentDestination
  connectorUrl: string
  ownerKey: string
  connected: boolean | null
}): ReactElement {
  const [error, setError] = useState<string | null>(null)
  return (
    <div className="flex flex-col gap-3">
      <ol className="flex flex-col gap-1 rounded-xl bg-surface-sunken p-1.5">
        <Step n={1} text="Copy your private Kore link.">
          <CopyButton variant="default" text={connectorUrl} label="Copy link" onError={setError} />
        </Step>
        <Step n={2} text={agent.howToAdd}>
          <Button size="xs" variant="outline" onClick={() => openUrlSync(agent.connectorsUrl)}>
            Open {agent.name}
            <ExternalLink aria-hidden data-icon="inline-end" />
          </Button>
        </Step>
        <Step
          n={3}
          text={`Kore opens a page: choose what ${agent.name} may do and paste your key.`}
        >
          <CopyButton text={ownerKey} label="Copy key" onError={setError} />
        </Step>
      </ol>
      <div className="flex items-center gap-3 px-3.5">
        <span className="min-w-0 flex-1 text-xs text-text-muted">
          Optional: paste these instructions into {agent.name} so every chat checks your notes
          first.
        </span>
        <CopyButton
          text={buildCustomInstructions(agent.id === 'chatgpt' ? 'chatgpt' : 'claude')}
          label="Copy instructions"
          onError={setError}
        />
      </div>
      {error !== null ? <p className="text-xs text-destructive">{error}</p> : null}
      <div
        className="flex min-h-6 items-center gap-2 px-3.5 text-xs text-text-muted"
        aria-live="polite"
      >
        {connected === true ? (
          <>
            <ConnectedPill />
            <span>{agent.name} can use your notes now.</span>
          </>
        ) : (
          <>
            <Spinner />
            <span>Waiting for {agent.name} to connect…</span>
          </>
        )}
      </div>
    </div>
  )
}

function Step({
  n,
  text,
  children,
}: {
  n: number
  text: string
  children: ReactNode
}): ReactElement {
  return (
    <li className="flex items-center gap-3 rounded-lg px-2 py-2">
      <span
        aria-hidden
        className="flex size-6 shrink-0 items-center justify-center rounded-full bg-surface-active text-xs font-semibold text-text tabular-nums"
      >
        {n}
      </span>
      <span className="min-w-0 flex-1 text-xs text-text-secondary">{text}</span>
      <span className="shrink-0">{children}</span>
    </li>
  )
}

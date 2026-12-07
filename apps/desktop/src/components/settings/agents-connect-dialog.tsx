import { useState, type ReactElement } from 'react'
import { agentSetupMessage, buildCustomInstructions, remoteMcpConfigJson } from '@kore/core'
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
import { AgentMark, ConnectedPill, type CloudAgentDestination } from './agent-destinations'
import { CopyButton } from './copy-button'
import type { KoreCloudConnection } from './use-kore-cloud-agents'

/** What the dialog connects: one agent Kore knows, or any other app. */
export type ConnectTarget = { kind: 'agent'; agent: CloudAgentDestination } | { kind: 'other' }

/**
 * Connecting one destination, in numbered steps with the button for each
 * step beside it. A known agent needs Kore's link (as a connector, or inside
 * a message to it) and then the owner key on Kore's approval page; the dialog
 * says so the moment it shows up connected. Any other app gets the link, the
 * key, and a JSON config for apps set up by file. Without Kore Cloud there
 * is no link to give, so it offers to set Kore Cloud up instead.
 */
export function AgentsConnectDialog({
  target,
  onOpenChange,
  connection,
  connected,
  onSetUpCloud,
}: {
  target: ConnectTarget | null
  onOpenChange: (open: boolean) => void
  /** Kore Cloud's link and key; null when this vault has none. */
  connection: KoreCloudConnection | null | undefined
  /** Whether the target agent shows up on Kore Cloud yet. */
  connected: boolean
  onSetUpCloud: () => void
}): ReactElement {
  const agent = target?.kind === 'agent' ? target.agent : null
  const name = agent?.name ?? 'any app'
  const ownerKey = connection?.ownerKey ?? null
  return (
    <Dialog open={target !== null} onOpenChange={onOpenChange}>
      <DialogContent className="w-120">
        <DialogHeader className="items-start gap-3">
          <AgentMark path={agent?.path ?? null} large />
          <DialogTitle>Add Kore to {name}</DialogTitle>
          <DialogDescription>
            {agent === null
              ? 'Works with any app or agent that takes an MCP server by link. Private notes never leave your devices.'
              : `${name} can search, read and write your notes, even when this Mac is off. Private notes never leave your devices.`}
          </DialogDescription>
        </DialogHeader>
        {target === null ? null : connection == null || ownerKey === null ? (
          <NeedsKoreCloud name={agent?.name ?? 'Any app'} onSetUp={onSetUpCloud} />
        ) : agent === null ? (
          <OtherAppSteps connectorUrl={connection.url} ownerKey={ownerKey} />
        ) : (
          <AgentSteps
            agent={agent}
            connectorUrl={connection.url}
            ownerKey={ownerKey}
            connected={connected}
          />
        )}
      </DialogContent>
    </Dialog>
  )
}

function NeedsKoreCloud({ name, onSetUp }: { name: string; onSetUp: () => void }): ReactElement {
  return (
    <div className="flex flex-col items-start gap-3 rounded-xl bg-surface-sunken p-3.5">
      <p className="text-sm text-text-secondary">
        {name} reaches your notes through Kore Cloud. It runs free in your own Cloudflare account,
        and takes about two minutes to set up.
      </p>
      <Button size="sm" onClick={onSetUp}>
        Set up Kore Cloud
      </Button>
    </div>
  )
}

interface StepSpec {
  text: string
  action: ReactElement
}

/** A known agent: Kore's link (as a connector, or inside a message), then the key. */
function AgentSteps({
  agent,
  connectorUrl,
  ownerKey,
  connected,
}: {
  agent: CloudAgentDestination
  connectorUrl: string
  ownerKey: string
  connected: boolean
}): ReactElement {
  const [error, setError] = useState<string | null>(null)
  const { addBy } = agent
  const open = (url: string, primary: boolean): ReactElement => (
    <Button size="xs" variant={primary ? 'default' : 'outline'} onClick={() => openUrlSync(url)}>
      Open {agent.name}
      <ExternalLink aria-hidden data-icon="inline-end" />
    </Button>
  )
  const copy = (text: string, label: string): ReactElement => (
    <CopyButton variant="default" text={text} label={label} onError={setError} />
  )
  const addSteps = (): StepSpec[] => {
    switch (addBy.kind) {
      case 'install':
        // The app's own link carries Kore's name and link: one press.
        return [{ text: addBy.howTo, action: open(addBy.url(connectorUrl), true) }]
      case 'connector':
        return [
          { text: 'Copy your Kore link.', action: copy(connectorUrl, 'Copy link') },
          { text: addBy.howTo, action: open(addBy.url, false) },
        ]
      case 'message':
        return [
          {
            text: `Copy this message and send it to ${agent.name}.`,
            action: copy(agentSetupMessage(connectorUrl), 'Copy message'),
          },
        ]
    }
  }
  const steps: StepSpec[] = [
    ...addSteps(),
    {
      text: `Kore opens a page: choose what ${agent.name} may do and paste your key.`,
      action: <CopyButton text={ownerKey} label="Copy key" onError={setError} />,
    },
  ]
  return (
    <div className="flex flex-col gap-3">
      <Steps steps={steps} />
      {addBy.kind !== 'message' ? (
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
      ) : null}
      {error !== null ? <p className="text-xs text-destructive">{error}</p> : null}
      <div
        className="flex min-h-6 items-center gap-2 px-3.5 text-xs text-text-muted"
        aria-live="polite"
      >
        {connected ? (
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

/** Any other app: the link, the key for Kore's page, or a JSON config carrying the key. */
function OtherAppSteps({
  connectorUrl,
  ownerKey,
}: {
  connectorUrl: string
  ownerKey: string
}): ReactElement {
  const [error, setError] = useState<string | null>(null)
  return (
    <div className="flex flex-col gap-3">
      <Steps
        steps={[
          {
            text: 'Where the app asks for a server URL, paste your link.',
            action: (
              <CopyButton
                variant="default"
                text={connectorUrl}
                label="Copy link"
                onError={setError}
              />
            ),
          },
          {
            text: 'If it opens a Kore page, paste your key there and approve.',
            action: <CopyButton text={ownerKey} label="Copy key" onError={setError} />,
          },
          {
            text: 'If it wants a JSON config instead, paste this. It carries your key.',
            action: (
              <CopyButton
                text={remoteMcpConfigJson(connectorUrl, ownerKey)}
                label="Copy JSON"
                onError={setError}
              />
            ),
          },
        ]}
      />
      {error !== null ? <p className="text-xs text-destructive">{error}</p> : null}
    </div>
  )
}

/** Numbered steps, each with its button beside it. */
function Steps({ steps }: { steps: readonly StepSpec[] }): ReactElement {
  return (
    <ol className="flex flex-col gap-1 rounded-xl bg-surface-sunken p-1.5">
      {steps.map((step, index) => (
        <li key={step.text} className="flex items-center gap-3 rounded-lg px-2 py-2">
          <span
            aria-hidden
            className="flex size-6 shrink-0 items-center justify-center rounded-full bg-surface-active text-xs font-semibold text-text tabular-nums"
          >
            {index + 1}
          </span>
          <span className="min-w-0 flex-1 text-xs text-text-secondary">{step.text}</span>
          <span className="shrink-0">{step.action}</span>
        </li>
      ))}
    </ol>
  )
}

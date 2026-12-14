import { useState, type ReactElement } from 'react'
import {
  agentSetupMessage,
  buildCustomInstructions,
  errorMessage,
  remoteCodingAgentSetup,
  remoteMcpConfigJson,
  type KoreCloudAgent,
} from '@kore/core'
import { Check, ExternalLink } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { Spinner } from '@/components/ui/spinner'
import { openUrlSync } from '@/lib/open-url'
import {
  codingGrantsOf,
  ConnectedPill,
  grantsOf,
  type CloudAgentDestination,
  type MacAgent,
} from './agent-destinations'
import { CopyButton } from './copy-button'
import type { KoreCloudAgents, KoreCloudConnection } from './use-kore-cloud-agents'
import { RESTART_HINT, type LocalApps } from './use-local-apps'

/** What a Connect Agents sheet is about: one row of the list. */
export type ConnectTarget =
  | { kind: 'agent'; agent: CloudAgentDestination }
  | { kind: 'coding'; app: MacAgent }
  | { kind: 'granted'; agent: KoreCloudAgent }
  | { kind: 'other' }

/** The sheet's head: the agent's name, its logo and one line on what it gets. */
export function connectTargetHead(target: ConnectTarget): {
  name: string
  path: string | null
  description: string
} {
  switch (target.kind) {
    case 'agent':
      return {
        name: target.agent.name,
        path: target.agent.path,
        description: `${target.agent.name} can search, read and write your notes, even when your Mac is off. Private notes never leave your devices.`,
      }
    case 'coding':
      return {
        name: target.app.name,
        path: target.app.path,
        description: `${target.app.name} can search, read and write your notes while you code. Private notes never leave your devices.`,
      }
    case 'granted':
      return {
        name: target.agent.name,
        path: null,
        description: 'An agent you let in through Kore Cloud.',
      }
    case 'other':
      return {
        name: 'any other app',
        path: null,
        description:
          'Works with any app or agent that takes an MCP server by link. Private notes never leave your devices.',
      }
  }
}

interface AgentConnectStepsProps {
  target: ConnectTarget
  cloud: KoreCloudAgents
  /** The coding agents on this Mac; null on the iPhone, which sets them up through Kore Cloud. */
  local: LocalApps | null
  /** Where Kore Cloud is set up; absent on the iPhone, which sets it up from the Mac. */
  onSetUpCloud?: () => void
}

/**
 * How one agent gets Kore, in numbered steps with the button for each step
 * beside it, and whether it has Kore yet: the body of the Connect Agents
 * sheet, the same on the Mac (a dialog) and the iPhone (a drawer). An agent
 * on the web needs Kore's link (as a connector, or inside a message) and
 * then a key on Kore's approval page; the sheet says so the moment it shows
 * up connected. A coding agent is added to this Mac in one click, or from
 * the iPhone by Kore Cloud's link. Any other app gets the link, the key, and
 * a JSON config.
 */
export function AgentConnectSteps({
  target,
  cloud,
  local,
  onSetUpCloud,
}: AgentConnectStepsProps): ReactElement {
  const { connection, agents, disconnect } = cloud
  if (target.kind === 'coding' && local !== null) {
    return <LocalAppSteps app={target.app} local={local} />
  }
  if (target.kind === 'granted') {
    return <Status name={target.agent.name} grants={[target.agent]} disconnect={disconnect} />
  }
  if (connection === undefined) {
    return <Spinner />
  }
  if (connection === null) {
    return <NeedsKoreCloud name={connectTargetHead(target).name} onSetUp={onSetUpCloud} />
  }
  if (target.kind === 'other') {
    return <OtherAppSteps connection={connection} />
  }
  const { name, grants } =
    target.kind === 'agent'
      ? { name: target.agent.name, grants: grantsOf(target.agent, agents) }
      : { name: target.app.name, grants: codingGrantsOf(target.app, agents) }
  return (
    <div className="flex flex-col gap-3">
      {target.kind === 'agent' ? (
        <CloudAgentSteps agent={target.agent} connection={connection} />
      ) : (
        <RemoteCodingSteps app={target.app} connection={connection} />
      )}
      <Status name={name} grants={grants} disconnect={disconnect} />
    </div>
  )
}

function NeedsKoreCloud({
  name,
  onSetUp,
}: {
  name: string
  onSetUp: (() => void) | undefined
}): ReactElement {
  return (
    <div className="flex flex-col items-start gap-3 rounded-xl bg-surface-sunken p-3.5">
      <p className="text-sm text-text-secondary">
        Connecting {name} needs Kore Cloud. It runs free in your own Cloudflare account, and takes
        about two minutes to set up
        {onSetUp === undefined ? ' from Kore on your Mac.' : '.'}
      </p>
      {onSetUp !== undefined ? (
        <Button size="sm" onClick={onSetUp}>
          Set up Kore Cloud
        </Button>
      ) : null}
    </div>
  )
}

interface StepSpec {
  text: string
  action: ReactElement | null
}

/** The last step of every Kore Cloud sign-in: Kore's approval page takes the key. */
function keyStep(
  name: string,
  connection: KoreCloudConnection,
  setError: (message: string | null) => void,
): StepSpec {
  return {
    text: `Kore opens a page: choose what ${name} may do and paste your key.`,
    action: <CopyButton text={connection.key} label="Copy key" onError={setError} />,
  }
}

/** An agent on the web: Kore's link (as a connector, or inside a message), then the key. */
function CloudAgentSteps({
  agent,
  connection,
}: {
  agent: CloudAgentDestination
  connection: KoreCloudConnection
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
        return [{ text: addBy.howTo, action: open(addBy.url(connection.url), true) }]
      case 'connector':
        return [
          { text: 'Copy your Kore link.', action: copy(connection.url, 'Copy link') },
          { text: addBy.howTo, action: open(addBy.url, false) },
        ]
      case 'message':
        return [
          {
            text: `Copy this message and send it to ${agent.name}.`,
            action: copy(agentSetupMessage(connection.url), 'Copy message'),
          },
        ]
    }
  }
  return (
    <div className="flex flex-col gap-3">
      <Steps steps={[...addSteps(), keyStep(agent.name, connection, setError)]} />
      {addBy.kind !== 'message' ? (
        <div className="@container px-3.5">
          <div className="flex flex-col items-start gap-2 @sm:flex-row @sm:items-center @sm:gap-3">
            <span className="min-w-0 flex-1 text-[13px] text-text-muted @sm:text-xs">
              Optional: paste these instructions into {agent.name} so every chat checks your notes
              first.
            </span>
            <CopyButton
              text={buildCustomInstructions(agent.id === 'chatgpt' ? 'chatgpt' : 'claude')}
              label="Copy instructions"
              onError={setError}
            />
          </div>
        </div>
      ) : null}
      <ErrorLine error={error} />
    </div>
  )
}

/** A coding agent set up from the iPhone: its own command for Kore Cloud's link, then the key. */
function RemoteCodingSteps({
  app,
  connection,
}: {
  app: MacAgent
  connection: KoreCloudConnection
}): ReactElement {
  const [error, setError] = useState<string | null>(null)
  const setup = remoteCodingAgentSetup(connection.url)
  const copy = (text: string, label: string): ReactElement => (
    <CopyButton variant="default" text={text} label={label} onError={setError} />
  )
  const first: StepSpec[] = (() => {
    switch (app.id) {
      case 'claude-code':
        return [
          {
            text: 'On your computer, run this in Terminal.',
            action: copy(setup.claudeCodeCommand, 'Copy command'),
          },
          { text: 'In Claude Code, type /mcp, choose kore and sign in.', action: null },
        ]
      case 'codex':
        return [
          {
            text: 'On your computer, run this in Terminal. It signs Codex in.',
            action: copy(setup.codexCommand, 'Copy command'),
          },
        ]
      case 'cursor':
        return [
          {
            text: 'In Cursor, open Settings, then MCP, add a new server and paste this.',
            action: copy(setup.cursorJson, 'Copy JSON'),
          },
        ]
    }
  })()
  return (
    <div className="flex flex-col gap-3">
      <Steps steps={[...first, keyStep(app.name, connection, setError)]} />
      <ErrorLine error={error} />
    </div>
  )
}

/** A coding agent on this Mac: one click writes Kore into its own config. */
function LocalAppSteps({ app, local }: { app: MacAgent; local: LocalApps }): ReactElement {
  const [error, setError] = useState<string | null>(null)
  const state = local.stateOf(app)
  const manual = local.manualSetup(app)
  const busy = local.busy === app.id
  const copyManual = (variant: 'default' | 'outline'): ReactElement | null =>
    manual !== null ? (
      <CopyButton variant={variant} text={manual.text} label={manual.label} onError={setError} />
    ) : null
  const steps: StepSpec[] =
    app.id === 'codex'
      ? [{ text: 'Paste this command in Terminal once.', action: copyManual('default') }]
      : [
          {
            text: `Add Kore to ${app.name} on this Mac.`,
            action:
              state === 'connected' && !busy ? (
                <span className="inline-flex h-6 items-center gap-1 px-2 text-xs font-medium text-success">
                  <Check aria-hidden className="size-3.5" />
                  Added
                </span>
              ) : (
                <Button
                  size="xs"
                  disabled={state === null || local.cliPath === null || local.busy !== null}
                  onClick={() => void local.connect(app)}
                >
                  {busy ? 'Adding…' : state === 'pinned' ? 'Update' : 'Add'}
                </Button>
              ),
          },
          {
            text:
              app.id === 'cursor'
                ? 'Or paste this into Cursor’s mcp.json yourself.'
                : 'Or run this in Terminal yourself.',
            action: copyManual('outline'),
          },
        ]
  const connected = state === 'connected' && !busy
  const appError = local.error?.app === app.id ? local.error.message : null
  return (
    <div className="flex flex-col gap-3">
      <Steps steps={steps} />
      <ErrorLine error={appError ?? error} />
      {app.id !== 'codex' ? (
        <div
          className="flex min-h-6 items-center gap-2 px-3.5 text-xs text-text-muted"
          aria-live="polite"
        >
          {connected ? (
            <>
              <ConnectedPill />
              <span>
                {local.done === app.id ? RESTART_HINT[app.id] : `${app.name} has your notes.`}
              </span>
            </>
          ) : (
            <span>Not connected yet.</span>
          )}
        </div>
      ) : null}
    </div>
  )
}

/** Any other app: the link, the key for Kore's page, or a JSON config carrying the owner key. */
function OtherAppSteps({ connection }: { connection: KoreCloudConnection }): ReactElement {
  const [error, setError] = useState<string | null>(null)
  const steps: StepSpec[] = [
    {
      text: 'Where the app asks for a server URL, paste your link.',
      action: (
        <CopyButton variant="default" text={connection.url} label="Copy link" onError={setError} />
      ),
    },
    {
      text: 'If it opens a Kore page, paste your key there and approve.',
      action: <CopyButton text={connection.key} label="Copy key" onError={setError} />,
    },
  ]
  // A bearer header takes only the owner key, which only the Mac holds.
  if (connection.owner) {
    steps.push({
      text: 'If it wants a JSON config instead, paste this. It carries your key.',
      action: (
        <CopyButton
          text={remoteMcpConfigJson(connection.url, connection.key)}
          label="Copy JSON"
          onError={setError}
        />
      ),
    })
  }
  return (
    <div className="flex flex-col gap-3">
      <Steps steps={steps} />
      <ErrorLine error={error} />
    </div>
  )
}

/**
 * Whether the agent has Kore: Connected (with Disconnect where this device
 * holds the owner key), or waiting while the list refreshes every few seconds.
 */
function Status({
  name,
  grants,
  disconnect,
}: {
  name: string
  /** The agent's grants on Kore Cloud: none until it connects. */
  grants: readonly KoreCloudAgent[]
  disconnect: KoreCloudAgents['disconnect']
}): ReactElement {
  const [error, setError] = useState<string | null>(null)
  const connected = grants.length > 0
  const access = grants[0]?.access
  return (
    <div className="flex flex-col gap-2">
      <div
        className="flex min-h-7 items-center gap-2 px-3.5 text-xs text-text-muted"
        aria-live="polite"
      >
        {connected ? (
          <>
            <ConnectedPill />
            <span className="min-w-0 flex-1">
              {access === 'read'
                ? `${name} can read your notes.`
                : `${name} can use your notes now.`}
            </span>
            {disconnect !== null ? (
              <Button
                size="xs"
                variant="ghost"
                className="text-destructive"
                onClick={() => {
                  setError(null)
                  disconnect(grants).catch((caught: unknown) => setError(errorMessage(caught)))
                }}
              >
                Disconnect
              </Button>
            ) : null}
          </>
        ) : (
          <>
            <Spinner />
            <span>Waiting for {name} to connect…</span>
          </>
        )}
      </div>
      <ErrorLine error={error} />
    </div>
  )
}

function ErrorLine({ error }: { error: string | null }): ReactElement | null {
  return error !== null ? <p className="px-3.5 text-xs text-destructive">{error}</p> : null
}

/**
 * Numbered steps, each with its button beside it; on a phone-wide sheet the
 * button goes under its text, so the text keeps the width to be read.
 */
function Steps({ steps }: { steps: readonly StepSpec[] }): ReactElement {
  return (
    <ol className="@container flex flex-col gap-1 rounded-xl bg-surface-sunken p-1.5">
      {steps.map((step, index) => (
        <li
          key={step.text}
          className="flex min-h-11 items-start gap-3 rounded-lg px-2 py-2 @sm:items-center"
        >
          <span
            aria-hidden
            className="flex size-6 shrink-0 items-center justify-center rounded-full bg-surface-active text-xs font-semibold text-text tabular-nums"
          >
            {index + 1}
          </span>
          <span className="flex min-w-0 flex-1 flex-col items-start gap-2 @sm:flex-row @sm:items-center @sm:gap-3">
            <span className="min-w-0 flex-1 pt-0.5 text-[13px] text-pretty text-text-secondary @sm:pt-0 @sm:text-xs">
              {step.text}
            </span>
            {step.action !== null ? <span className="shrink-0">{step.action}</span> : null}
          </span>
        </li>
      ))}
    </ol>
  )
}

import type { ReactElement, ReactNode } from 'react'
import { siClaude } from 'simple-icons'
import type { KoreCloudAgent } from '@kore/core'
import { Check, Terminal } from '@/components/icons'
import { cn } from '@/lib/utils'
import { BrandMark, GROK_PATH, OPENAI_PATH } from './provider-brands'

/** An agent on the web that reaches the vault through Kore Cloud. */
export interface WebAgentDestination {
  id: 'claude' | 'chatgpt' | 'grok'
  name: string
  /** Where the agent then has Kore: one short line under its name. */
  where: string
  path: string
  /** The page where its custom connectors are added. */
  connectorsUrl: string
  /** Step 2 of the connect dialog: what to press there, in that app's words. */
  howToAdd: string
  /** The sites it signs in from (the OAuth redirect host Kore Cloud records). */
  hosts: readonly string[]
  /** For agents approved before Kore Cloud recorded the host: the name they were given. */
  matches: RegExp
}

export const WEB_AGENTS: readonly WebAgentDestination[] = [
  {
    id: 'claude',
    name: 'Claude',
    where: 'Web, desktop and iPhone',
    path: siClaude.path,
    connectorsUrl: 'https://claude.ai/customize/connectors',
    howToAdd: 'In Claude, open Connectors, choose Add custom connector and paste the link.',
    hosts: ['claude.ai', 'claude.com'],
    matches: /claude/i,
  },
  {
    id: 'chatgpt',
    name: 'ChatGPT',
    where: 'On the web',
    path: OPENAI_PATH,
    connectorsUrl: 'https://chatgpt.com/plugins',
    howToAdd:
      'In ChatGPT, open Plugins, press +, choose Add custom MCP server and paste the link as the Server URL.',
    hosts: ['chatgpt.com', 'openai.com'],
    matches: /chatgpt|openai/i,
  },
  {
    id: 'grok',
    name: 'Grok',
    where: 'On the web',
    path: GROK_PATH,
    connectorsUrl: 'https://grok.com/connectors',
    howToAdd: 'In Grok, open Connectors, choose New Connector, then Custom, and paste the link.',
    hosts: ['grok.com', 'x.ai'],
    matches: /grok|xai/i,
  },
]

function servesHost(destination: WebAgentDestination, host: string): boolean {
  return destination.hosts.some((site) => host === site || host.endsWith(`.${site}`))
}

/**
 * The web agent a Kore Cloud agent is: by the site it signed in from, which
 * holds whatever the user named it on the consent page; by that name only
 * for agents approved before Kore Cloud recorded the site.
 */
export function webAgentOf(agent: KoreCloudAgent): WebAgentDestination | undefined {
  const host = agent.host ?? null
  return WEB_AGENTS.find((destination) =>
    host !== null ? servesHost(destination, host) : destination.matches.test(agent.name),
  )
}

/** Whether any agent Kore Cloud lists is this destination; null while unknown. */
export function isWebAgentConnected(
  destination: WebAgentDestination,
  agents: readonly KoreCloudAgent[] | null,
): boolean | null {
  return agents === null ? null : agents.some((agent) => webAgentOf(agent) === destination)
}

/**
 * The round mark a destination wears: its real logo (the generic plug for
 * an agent Kore doesn't know), or the terminal for the apps on this Mac.
 */
export function AgentMark({
  path,
  local = false,
  small = false,
}: {
  path: string | null
  local?: boolean
  small?: boolean
}): ReactElement {
  const glyph = small ? 'size-4' : 'size-5'
  return (
    <span
      className={cn(
        'flex shrink-0 items-center justify-center rounded-full bg-surface-active text-text',
        small ? 'size-8' : 'size-10',
      )}
    >
      {local ? (
        <Terminal aria-hidden className={glyph} />
      ) : (
        <BrandMark path={path} className={glyph} />
      )}
    </span>
  )
}

/** "Connected" with a check, in the success ink: the one state a tile announces. */
export function ConnectedPill(): ReactElement {
  return (
    <span className="inline-flex h-6 items-center gap-1 rounded-full bg-success-soft px-2 text-xs font-medium text-success">
      <Check aria-hidden className="size-3.5" />
      Connected
    </span>
  )
}

/**
 * One agent destination as a card: logo, name, where it then works, and its
 * one action (Connect, or Connected). Shared by the Mac's Agents page and
 * the iPhone's, which shows the cards without an action.
 */
export function AgentTile({
  name,
  where,
  path,
  local = false,
  action,
}: {
  name: string
  where: string
  path: string | null
  local?: boolean
  action?: ReactNode
}): ReactElement {
  return (
    <div
      role="group"
      aria-label={name}
      className="flex min-h-11 flex-col items-start gap-3 rounded-xl bg-surface p-3.5"
    >
      <AgentMark path={path} local={local} />
      <span className="flex min-w-0 flex-col">
        <span className="text-sm font-semibold text-text">{name}</span>
        <span className="text-xs text-text-muted">{where}</span>
      </span>
      {action !== undefined ? <div className="mt-auto">{action}</div> : null}
    </div>
  )
}

/** One agent as a list row: its mark, name, a short line, and an optional control. */
export function AgentRow({
  name,
  detail,
  path,
  action,
}: {
  name: string
  detail: string
  path: string | null
  action?: ReactNode
}): ReactElement {
  return (
    <div className="flex min-h-11 items-center gap-3">
      <AgentMark path={path} small />
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate text-sm text-text">{name}</span>
        <span className="text-xs text-text-muted">{detail}</span>
      </span>
      {action !== undefined ? <span className="shrink-0">{action}</span> : null}
    </div>
  )
}

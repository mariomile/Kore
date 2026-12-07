import type { ReactElement, ReactNode } from 'react'
import { siClaude, siCursor } from 'simple-icons'
import { claudeConnectorInstallUrl, type KoreCloudAgent } from '@kore/core'
import { Check, Terminal } from '@/components/icons'
import { cn } from '@/lib/utils'
import { BrandMark, GROK_PATH, OPENAI_PATH } from './provider-brands'

/**
 * How Kore gets into an agent: an install link that opens its connector
 * dialog with Kore filled in, a custom connector on its own page (the user
 * pastes the link), or a message to it.
 */
export type AddKoreBy =
  | {
      kind: 'connector'
      /** The page where its custom connectors are added. */
      url: string
      /** What to press there, in that app's words. */
      howTo: string
    }
  | {
      kind: 'install'
      /** Its connector dialog with Kore's name and this link filled in. */
      url: (connectorUrl: string) => string
      /** What to press there, in that app's words. */
      howTo: string
    }
  | { kind: 'message' }

/** An agent that reaches the vault through Kore Cloud, so it works with the Mac off. */
export interface CloudAgentDestination {
  id: 'claude' | 'chatgpt' | 'grok' | 'instinct'
  name: string
  /** Where the agent then has Kore: one short line under its name. */
  where: string
  /** Its logo as a 24×24 path; null wears the generic plug. */
  path: string | null
  addBy: AddKoreBy
  /** The sites it signs in from (the OAuth redirect host Kore Cloud records). */
  hosts: readonly string[]
  /** For agents approved before Kore Cloud recorded the host: the name they were given. */
  matches: RegExp
}

export const CLOUD_AGENTS: readonly CloudAgentDestination[] = [
  {
    id: 'claude',
    name: 'Claude',
    where: 'Web, desktop and iPhone',
    path: siClaude.path,
    addBy: {
      kind: 'install',
      url: claudeConnectorInstallUrl,
      howTo: 'Claude opens Add custom connector with Kore filled in: press Add.',
    },
    hosts: ['claude.ai', 'claude.com'],
    matches: /claude/i,
  },
  {
    id: 'chatgpt',
    name: 'ChatGPT',
    where: 'Web and app',
    path: OPENAI_PATH,
    addBy: {
      kind: 'connector',
      url: 'https://chatgpt.com/plugins',
      howTo:
        'In ChatGPT, open Plugins, press +, choose Add custom MCP server and paste the link as the Server URL.',
    },
    hosts: ['chatgpt.com', 'openai.com'],
    matches: /chatgpt|openai/i,
  },
  {
    id: 'grok',
    name: 'Grok',
    where: 'Web and app',
    path: GROK_PATH,
    addBy: {
      kind: 'connector',
      url: 'https://grok.com/connectors',
      howTo: 'In Grok, open Connectors, choose New Connector, then Custom, and paste the link.',
    },
    hosts: ['grok.com', 'x.ai'],
    matches: /grok|xai/i,
  },
  {
    id: 'instinct',
    name: 'Instinct',
    where: 'WhatsApp and iMessage',
    path: null,
    addBy: { kind: 'message' },
    hosts: ['instinct.com', 'instinct.co'],
    matches: /instinct/i,
  },
]

/**
 * The coding agents that run on the Mac and start `kore mcp` themselves.
 * Claude Desktop is left out: Claude's row already reaches it through the
 * connector, and its local config stays under Advanced.
 */
export const MAC_AGENTS = [
  { id: 'claude-code', name: 'Claude Code', path: siClaude.path },
  { id: 'cursor', name: 'Cursor', path: siCursor.path },
  { id: 'codex', name: 'Codex', path: OPENAI_PATH },
] as const

function servesHost(destination: CloudAgentDestination, host: string): boolean {
  return destination.hosts.some((site) => host === site || host.endsWith(`.${site}`))
}

/**
 * The destination a Kore Cloud agent is: by the site it signed in from, which
 * holds whatever the user named it on the consent page; by that name only
 * for agents approved before Kore Cloud recorded the site.
 */
export function cloudAgentOf(agent: KoreCloudAgent): CloudAgentDestination | undefined {
  const host = agent.host ?? null
  return CLOUD_AGENTS.find((destination) =>
    host !== null ? servesHost(destination, host) : destination.matches.test(agent.name),
  )
}

/** The Kore Cloud agents that are this destination (none while the list is unknown). */
export function grantsOf(
  destination: CloudAgentDestination,
  agents: readonly KoreCloudAgent[] | null,
): KoreCloudAgent[] {
  return agents?.filter((agent) => cloudAgentOf(agent) === destination) ?? []
}

/**
 * The round mark a destination wears: its real logo (the generic plug for
 * an agent Kore has no logo for), or the terminal for a command line.
 */
export function AgentMark({
  path,
  terminal = false,
  large = false,
}: {
  path: string | null
  terminal?: boolean
  large?: boolean
}): ReactElement {
  const glyph = large ? 'size-5' : 'size-4.5'
  return (
    <span
      className={cn(
        'flex shrink-0 items-center justify-center rounded-full bg-surface-active text-text',
        large ? 'size-10' : 'size-9',
      )}
    >
      {terminal ? (
        <Terminal aria-hidden className={glyph} />
      ) : (
        <BrandMark path={path} className={glyph} />
      )}
    </span>
  )
}

/** "Connected" with a check, in the success ink: the one state a row announces. */
export function ConnectedPill(): ReactElement {
  return (
    <span className="inline-flex h-6 items-center gap-1 rounded-full bg-success-soft px-2 text-xs font-medium text-success">
      <Check aria-hidden className="size-3.5" />
      Connected
    </span>
  )
}

/**
 * One destination in the "Add Kore to" list: its mark, name, a short line,
 * and its one control. Shared by the Mac's Agents page and the iPhone's.
 */
export function AgentRow({
  name,
  detail,
  path,
  error = null,
  action,
}: {
  name: string
  detail: string
  path: string | null
  error?: string | null
  action?: ReactNode
}): ReactElement {
  return (
    <li
      aria-label={name}
      className="flex min-h-14 items-center gap-3 rounded-xl px-2.5 py-2 transition-colors hover:bg-surface-hover"
    >
      <AgentMark path={path} />
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate text-sm font-medium text-text">{name}</span>
        <span className="truncate text-xs text-text-muted">{detail}</span>
        {error !== null ? <span className="text-xs text-destructive">{error}</span> : null}
      </span>
      {action !== undefined ? (
        <span className="flex shrink-0 items-center gap-1">{action}</span>
      ) : null}
    </li>
  )
}

import type { ReactElement } from 'react'
import { siClaude, siCursor } from 'simple-icons'
import { claudeConnectorInstallUrl, type KoreCloudAgent } from '@kore/core'
import { Check, ChevronRight, Terminal } from '@/components/icons'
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
 * The coding agents. On the Mac they start `kore mcp` themselves; set up
 * from the iPhone they reach Kore Cloud by its link instead. Claude Desktop
 * is left out: Claude's row already reaches it through the connector, and
 * its local config stays under Advanced.
 */
export const MAC_AGENTS = [
  { id: 'claude-code', name: 'Claude Code', path: siClaude.path, matches: /claude.?code/i },
  { id: 'cursor', name: 'Cursor', path: siCursor.path, matches: /cursor/i },
  { id: 'codex', name: 'Codex', path: OPENAI_PATH, matches: /codex/i },
] as const

export type MacAgent = (typeof MAC_AGENTS)[number]

function servesHost(destination: CloudAgentDestination, host: string): boolean {
  return destination.hosts.some((site) => host === site || host.endsWith(`.${site}`))
}

/** Coding agents sign in to Kore Cloud from the computer they run on. */
const LOOPBACK = new Set(['localhost', '127.0.0.1', '[::1]'])

/**
 * The coding agent a Kore Cloud agent is, by its name: they sign in from
 * the computer they run on, so their site says nothing.
 */
export function codingAgentOf(agent: KoreCloudAgent): MacAgent | undefined {
  const host = agent.host ?? null
  return host === null || LOOPBACK.has(host)
    ? MAC_AGENTS.find((app) => app.matches.test(agent.name))
    : undefined
}

/**
 * The destination a Kore Cloud agent is: by the site it signed in from, which
 * holds whatever the user named it on the consent page; by that name only
 * for agents approved before Kore Cloud recorded the site.
 */
export function cloudAgentOf(agent: KoreCloudAgent): CloudAgentDestination | undefined {
  if (codingAgentOf(agent) !== undefined) {
    return undefined
  }
  const host = agent.host ?? null
  return CLOUD_AGENTS.find((destination) =>
    host !== null ? servesHost(destination, host) : destination.matches.test(agent.name),
  )
}

/** The Kore Cloud agents that are this coding agent (none while the list is unknown). */
export function codingGrantsOf(
  app: MacAgent,
  agents: readonly KoreCloudAgent[] | null,
): KoreCloudAgent[] {
  return agents?.filter((agent) => codingAgentOf(agent) === app) ?? []
}

/** The Kore Cloud agents Kore has no row for, each listed under its own name. */
export function unknownAgents(agents: readonly KoreCloudAgent[] | null): KoreCloudAgent[] {
  return (
    agents?.filter(
      (agent) => cloudAgentOf(agent) === undefined && codingAgentOf(agent) === undefined,
    ) ?? []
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
 * One agent in the Connect Agents list: its mark, name, a short line, and
 * whether it has Kore. The whole row opens its connect steps. Shared by the
 * Mac's page and the iPhone's.
 */
export function AgentRow({
  name,
  detail,
  path,
  connected,
  onPress,
}: {
  name: string
  detail: string
  path: string | null
  connected: boolean
  onPress: () => void
}): ReactElement {
  return (
    <li aria-label={name}>
      <button
        type="button"
        onClick={onPress}
        className="flex min-h-14 w-full items-center gap-3 rounded-xl px-2.5 py-2 text-left transition-colors hover:bg-surface-hover focus-visible:bg-surface-hover focus-visible:outline-none active:bg-surface-active"
      >
        <AgentMark path={path} />
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="truncate text-sm font-medium text-text">{name}</span>
          <span className="truncate text-xs text-text-muted">{detail}</span>
        </span>
        <span className="flex shrink-0 items-center gap-1.5">
          {connected ? (
            <ConnectedPill />
          ) : (
            <span className="text-xs font-medium text-text-secondary">Connect</span>
          )}
          <ChevronRight aria-hidden className="size-4 text-text-muted" />
        </span>
      </button>
    </li>
  )
}

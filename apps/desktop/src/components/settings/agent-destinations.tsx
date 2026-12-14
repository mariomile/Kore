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
  /** Its logo as a 24×24 path. */
  path: string
  addBy: AddKoreBy
  /** The sites it signs in from (the OAuth redirect host Kore Cloud records). */
  hosts: readonly string[]
  /** For agents approved before Kore Cloud recorded the host: the name they were given. */
  matches: RegExp
}

// Instinct's walking figure, traced from its logo without the wordmark (a
// round mark can't carry a word). 24×24 viewBox, drawn with currentColor;
// its brush strokes are heavier than the original's, so at 18 px the figure
// carries the same weight as the marks around it.
const INSTINCT_PATH =
  'M11.64 .01c-.98 .06-1.84 .54-2.09 1.16c-.08 .2-.11 .26-.24 .44c-.3 .39-.33 .81-.13 1.53c.26 .91 1.14 1.5 2.69 1.82c.9 .19 1.4 .11 2.04-.32c.78-.51 1.2-1.63 .94-2.53c-.22-.78-.32-.94-.69-1.27c-.86-.73-1.36-.89-2.52-.83zm.45 1.52c.09 .01 .2 .05 .44 .14c.08 .02 .21 .06 .3 .08c.5 .11 .67 .38 .55 .85c-.21 .77-.97 1.19-1.91 1.06c-.92-.14-1.3-.75-.87-1.41c.29-.43 1.04-.79 1.49-.72zm-.85 3.92c-.19 .15-.28 .27-.67 .79c-.05 .08-.16 .2-.23 .28c-.28 .32-.27 .3-.83 1.21c-.32 .52-.35 .61-.39 1.08c-.03 .34-.07 .45-.28 .8c-.06 .1-.15 .26-.21 .37c-.12 .24-.21 .36-.37 .48c-.41 .34-.46 .42-.72 .96c-.38 .78-.31 1.27 .21 1.69c.55 .44 1.01 .28 1.17-.4c.06-.22 .16-.61 .23-.88c.04-.14 .06-.28 .09-.46c.06-.51 .19-.82 .53-1.24c.91-1.15 1.23-.96 1.33 .79c.02 .3 .04 .49 .1 .95c.09 .59 .08 .64-.12 1.05c-.33 .63-.4 .85-.45 1.37c-.03 .31-.05 .41-.15 .74c-.04 .13-.09 .34-.12 .47c-.05 .23-.15 .57-.36 1.16c-.11 .33-.13 .46-.1 .79c.02 .22 0 .33-.1 .7c-.11 .38-.15 .54-.22 .86c-.11 .58-.18 .66-.6 .79c-.38 .12-.47 .24-.53 .72c-.01 .09-.04 .26-.07 .39c-.05 .23-.05 .23-.05 .73c0 .51-.01 .65-.06 1.02c-.04 .37-.03 .56 .08 .76c.37 .75 1.06 .51 1.4-.49c.09-.26 .16-.4 .29-.61c.16-.25 .17-.26 .2-.36c.06-.16 .07-.24 .09-.67c.02-.51 .02-.57 0-.83c-.05-.54 .04-.94 .29-1.33c.15-.23 .19-.34 .23-.63c.04-.31 .06-.36 .27-.72c.04-.08 .09-.2 .14-.33c.08-.24 .13-.35 .31-.67c.07-.13 .18-.33 .24-.45c.06-.12 .12-.26 .15-.32c.26-.52 .49-.33 .85 .72c.11 .32 .15 .39 .34 .77c.26 .49 .47 1.08 .69 1.99c.14 .6 .25 .91 .51 1.63c.17 .44 .27 .78 .34 1.08c.11 .48 .17 .68 .29 .94c.36 .73 1.15 1.09 1.56 .7c.3-.28 .17-.83-.33-1.45c-.4-.49-.57-.85-.95-2.07c-.12-.35-.24-.71-.41-1.13c-.05-.14-.13-.36-.17-.48c-.03-.12-.11-.34-.16-.5c-.06-.16-.14-.42-.18-.59c-.04-.16-.1-.36-.12-.44c-.14-.45-.28-.95-.33-1.21c-.1-.49-.16-.62-.47-.96c-.29-.32-.34-.46-.37-1.01c-.04-.74-.06-.84-.25-1.28c-.18-.41-.26-.72-.35-1.42c-.02-.14-.05-.36-.07-.49c-.1-.59-.07-1.49 .06-1.89c.19-.6 .57-.4 1.2 .62c.19 .32 .34 .53 .54 .78c.23 .29 .67 .92 .74 1.06c.06 .12 .08 .2 .11 .43c.09 .59 .5 1.14 .89 1.2c.4 .06 .63-.21 .58-.7c-.05-.51-.17-.78-.52-1.19c-.1-.11-.23-.27-.29-.36c-.06-.09-.18-.25-.26-.37c-.19-.27-.24-.34-.37-.58c-.12-.22-.2-.34-.4-.62c-.28-.38-.37-.52-.64-1.04c-.1-.18-.22-.4-.28-.5c-.12-.23-.22-.43-.34-.73c-.05-.13-.13-.33-.18-.44c-.05-.12-.12-.3-.17-.41c-.07-.21-.13-.34-.2-.44c-.03-.06-.03-.06-.26-.06c-.31 0-.7-.06-1.15-.17c-.11-.03-.11-.03-.2 .05z'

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
    path: INSTINCT_PATH,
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

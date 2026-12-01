import { useState, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import { agentSkillStatus, errorMessage, type KoreCloudAgent } from '@kore/core'
import { Cloud } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { isMacosDesktop } from '@/lib/platform'
import { cn } from '@/lib/utils'
import { useGraph } from '@/providers/graph-provider'
import { settingsRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import {
  AgentRow,
  AgentTile,
  ConnectedPill,
  isWebAgentConnected,
  WEB_AGENTS,
  webAgentOf,
} from './agent-destinations'
import { AgentsConnectDialog, type ConnectTarget } from './agents-connect-dialog'
import { anyLocalAppConnected, useLocalMcpServers } from './agents-local-apps'
import { SettingsSection } from './section'
import { settingsSectionDomId } from './sections'
import { useKoreCloudAgents } from './use-kore-cloud-agents'

/**
 * Settings → Agents → Add Kore to: one card per agent (Claude, ChatGPT,
 * Grok, and the apps on this Mac), each with its real logo and one Connect.
 * Agents on the web go through Kore Cloud, so they work with this Mac off;
 * without it, Connect offers to set Kore Cloud up first. The technical ways
 * in (MCP config, skills, remote access) wait under Advanced. macOS desktop
 * only: the owner key lives on this Mac.
 */
export function AgentsSection(): ReactElement | null {
  const { graph } = useGraph()
  if (!isMacosDesktop || graph === null) {
    return null
  }
  return <AgentsConnect graphRoot={graph.root} />
}

function AgentsConnect({ graphRoot }: { graphRoot: string }): ReactElement {
  const { navigate } = useRouter()
  const [target, setTarget] = useState<ConnectTarget | null>(null)
  const watching = target?.kind === 'web'
  const { cloud, connectorUrl, agents, disconnect } = useKoreCloudAgents(graphRoot, watching)
  const localConnected = anyLocalAppConnected(useLocalMcpServers())
  const bridgeReady = useBridgeReady()
  const { data: skills } = useQuery({
    queryKey: ['agent-skill', graphRoot],
    queryFn: agentSkillStatus,
    enabled: bridgeReady,
  })

  function setUpCloud(): void {
    setTarget(null)
    navigate(settingsRoute('sync'))
    requestAnimationFrame(() =>
      document
        .getElementById(settingsSectionDomId('kore-cloud'))
        ?.scrollIntoView({ behavior: 'smooth', block: 'start' }),
    )
  }

  return (
    <SettingsSection id="agents">
      <div className="flex flex-col gap-4 px-3 py-3">
        <div className="grid grid-cols-2 gap-2">
          {WEB_AGENTS.map((agent) => (
            <AgentTile
              key={agent.id}
              name={agent.name}
              where={agent.where}
              path={agent.path}
              action={
                isWebAgentConnected(agent, agents) === true ? (
                  <ConnectedPill />
                ) : (
                  <Button size="xs" onClick={() => setTarget({ kind: 'web', agent })}>
                    Connect
                  </Button>
                )
              }
            />
          ))}
          <AgentTile
            name="Apps on this Mac"
            where="Claude Code, Codex, Cursor"
            path={null}
            local
            action={
              <span className="flex items-center gap-2">
                {localConnected ? <ConnectedPill /> : null}
                <Button
                  size="xs"
                  variant={localConnected ? 'outline' : 'default'}
                  disabled={skills === undefined}
                  onClick={() => setTarget({ kind: 'local' })}
                >
                  {localConnected ? 'Manage' : 'Connect'}
                </Button>
              </span>
            }
          />
        </div>
        <CloudNote on={cloud != null} unknown={cloud === undefined} onSetUp={setUpCloud} />
        {agents !== null && agents.length > 0 ? (
          <ConnectedAgents agents={agents} onDisconnect={disconnect} />
        ) : null}
      </div>
      <AgentsConnectDialog
        target={target}
        onOpenChange={(open) => {
          if (!open) {
            setTarget(null)
          }
        }}
        cloud={cloud}
        connectorUrl={connectorUrl}
        connected={target?.kind === 'web' ? isWebAgentConnected(target.agent, agents) : null}
        cliPath={skills?.cliPath ?? null}
        onSetUpCloud={setUpCloud}
      />
    </SettingsSection>
  )
}

/** How agents on the web get in: through Kore Cloud, or a nudge to set it up. */
function CloudNote({
  on,
  unknown,
  onSetUp,
}: {
  on: boolean
  unknown: boolean
  onSetUp: () => void
}): ReactElement | null {
  if (unknown) {
    return null
  }
  return (
    <div className="flex items-center gap-3 px-1">
      <span
        className={cn(
          'flex size-8 shrink-0 items-center justify-center rounded-full',
          on ? 'bg-accent-soft text-accent-soft-text' : 'bg-surface-active text-text-secondary',
        )}
      >
        <Cloud aria-hidden className="size-4" />
      </span>
      <p className="min-w-0 flex-1 text-xs text-text-secondary">
        {on
          ? 'Agents on the web go through your Kore Cloud, so they work even when this Mac is off.'
          : 'Claude, ChatGPT and Grok reach your notes through Kore Cloud, free in your own Cloudflare account.'}
      </p>
      {on ? null : (
        <Button size="xs" variant="outline" onClick={onSetUp}>
          Set up Kore Cloud
        </Button>
      )}
    </div>
  )
}

/** Every agent Kore Cloud let in, with its logo, what it may do, and a way to cut it off. */
function ConnectedAgents({
  agents,
  onDisconnect,
}: {
  agents: readonly KoreCloudAgent[]
  onDisconnect: (agent: KoreCloudAgent) => Promise<void>
}): ReactElement {
  const [error, setError] = useState<string | null>(null)
  return (
    <div className="flex flex-col gap-1">
      <span className="px-1 text-[13px] font-medium text-text-muted">Connected agents</span>
      <ul className="flex flex-col">
        {agents.map((agent) => (
          <li key={agent.id} className="px-1">
            <AgentRow
              name={agent.name}
              detail={agent.access === 'read' ? 'Reads your notes' : 'Reads and writes'}
              path={webAgentOf(agent)?.path ?? null}
              action={
                <Button
                  size="xs"
                  variant="ghost"
                  aria-label={`Disconnect ${agent.name}`}
                  onClick={() => {
                    setError(null)
                    onDisconnect(agent).catch((caught: unknown) => setError(errorMessage(caught)))
                  }}
                >
                  Disconnect
                </Button>
              }
            />
          </li>
        ))}
      </ul>
      {error !== null ? <p className="px-1 text-xs text-destructive">{error}</p> : null}
    </div>
  )
}

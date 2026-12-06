import { useState, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import { agentSkillStatus, errorMessage, type KoreCloudAgent } from '@kore/core'
import { MoreHorizontal } from '@/components/icons'
import { Button } from '@/components/ui/button'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { isMacosDesktop } from '@/lib/platform'
import { useGraph } from '@/providers/graph-provider'
import { settingsRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { AgentRow, CLOUD_AGENTS, cloudAgentOf, ConnectedPill, grantsOf } from './agent-destinations'
import { AgentsConnectDialog, type ConnectTarget } from './agents-connect-dialog'
import { AgentsKoreLink } from './agents-kore-link'
import { AgentsLocalApps } from './agents-local-apps'
import { SettingsSection } from './section'
import { useKoreCloudAgents } from './use-kore-cloud-agents'

/**
 * Settings → Agents → Add Kore to. On top, the Kore link and key: all any
 * app that takes an MCP server by link needs. Under it one list, each agent
 * with its real logo, whether it has Kore, and one action: the agents on
 * the web and Instinct go through Kore Cloud (so they work with this Mac
 * off), the coding agents on this Mac are added in one click, and "Any other
 * app" gets the link, the key or a JSON config. Agents Kore Cloud let in
 * under a name Kore doesn't know show up in the list too, so each one can be
 * disconnected. The technical ways in wait under Advanced. macOS desktop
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
  const { connection, agents, disconnect } = useKoreCloudAgents(graphRoot, target !== null)
  const [error, setError] = useState<string | null>(null)
  const bridgeReady = useBridgeReady()
  const { data: skills } = useQuery({
    queryKey: ['agent-skill', graphRoot],
    queryFn: agentSkillStatus,
    enabled: bridgeReady,
  })
  const unknown = agents?.filter((agent) => cloudAgentOf(agent) === undefined) ?? []

  function setUpCloud(): void {
    setTarget(null)
    navigate(settingsRoute('sync'))
  }

  function cutOff(revoked: readonly KoreCloudAgent[]): void {
    setError(null)
    disconnect?.(revoked).catch((caught: unknown) => setError(errorMessage(caught)))
  }

  return (
    <SettingsSection id="agents">
      <div className="flex flex-col gap-4 px-3 py-3">
        <div className="rounded-2xl bg-surface">
          <AgentsKoreLink connection={connection} onSetUp={setUpCloud} />
        </div>
        <ul className="flex flex-col rounded-2xl bg-surface p-1.5">
          {CLOUD_AGENTS.map((agent) => {
            const grants = grantsOf(agent, agents)
            return (
              <AgentRow
                key={agent.id}
                name={agent.name}
                detail={agent.where}
                path={agent.path}
                action={
                  grants.length > 0 ? (
                    <Connected name={agent.name} onDisconnect={() => cutOff(grants)} />
                  ) : (
                    <Button size="xs" onClick={() => setTarget({ kind: 'agent', agent })}>
                      Add
                    </Button>
                  )
                }
              />
            )
          })}
          <AgentsLocalApps cliPath={skills?.cliPath ?? null} />
          {unknown.map((agent) => (
            <AgentRow
              key={agent.id}
              name={agent.name}
              detail={agent.access === 'read' ? 'Reads your notes' : 'Reads and writes'}
              path={null}
              action={<Connected name={agent.name} onDisconnect={() => cutOff([agent])} />}
            />
          ))}
          <AgentRow
            name="Any other app"
            detail="Anything that takes an MCP server"
            path={null}
            action={
              <Button size="xs" variant="outline" onClick={() => setTarget({ kind: 'other' })}>
                Add
              </Button>
            }
          />
        </ul>
        {error !== null ? <p className="px-1 text-xs text-destructive">{error}</p> : null}
      </div>
      <AgentsConnectDialog
        target={target}
        onOpenChange={(open) => {
          if (!open) {
            setTarget(null)
          }
        }}
        connection={connection}
        connected={target?.kind === 'agent' && grantsOf(target.agent, agents).length > 0}
        onSetUpCloud={setUpCloud}
      />
    </SettingsSection>
  )
}

/** Connected, with a menu holding the one thing to do next: cut the agent off. */
function Connected({
  name,
  onDisconnect,
}: {
  name: string
  onDisconnect: () => void
}): ReactElement {
  return (
    <>
      <ConnectedPill />
      <DropdownMenu>
        <DropdownMenuTrigger
          render={
            <Button
              size="icon-xs"
              variant="ghost"
              className="rounded-full"
              aria-label={`${name} options`}
            >
              <MoreHorizontal aria-hidden />
            </Button>
          }
        />
        <DropdownMenuContent align="end" sideOffset={4} className="w-44">
          <DropdownMenuItem variant="destructive" onClick={onDisconnect}>
            Disconnect {name}
          </DropdownMenuItem>
        </DropdownMenuContent>
      </DropdownMenu>
    </>
  )
}

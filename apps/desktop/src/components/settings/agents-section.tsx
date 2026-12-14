import { useState, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import { agentSkillStatus } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { isMacosDesktop } from '@/lib/platform'
import { useGraph } from '@/providers/graph-provider'
import { settingsRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { AgentsConnectDialog } from './agents-connect-dialog'
import { AgentsKoreLink } from './agents-kore-link'
import { AgentList } from './agent-list'
import type { ConnectTarget } from './agent-connect-steps'
import { SettingsSection } from './section'
import { useKoreCloudAgents } from './use-kore-cloud-agents'
import { useLocalApps } from './use-local-apps'

/**
 * Settings → Connect Agents. On top, the Kore link and key: all any app
 * that takes an MCP server by link needs. Under it one list, each agent
 * with its real logo and whether it has Kore; tapping one opens its steps.
 * The agents on the web and Instinct go through Kore Cloud (so they work
 * with this Mac off), the coding agents on this Mac are added in one click,
 * and "Any other app" gets the link, the key or a JSON config. Agents Kore
 * Cloud let in under a name Kore doesn't know show up in the list too, so
 * each one can be disconnected. The technical ways in wait under Advanced.
 * macOS desktop only: the owner key lives on this Mac.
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
  const cloud = useKoreCloudAgents(graphRoot, target !== null)
  const bridgeReady = useBridgeReady()
  const { data: skills } = useQuery({
    queryKey: ['agent-skill', graphRoot],
    queryFn: agentSkillStatus,
    enabled: bridgeReady,
  })
  const local = useLocalApps(skills?.cliPath ?? null)

  function setUpCloud(): void {
    setTarget(null)
    navigate(settingsRoute('sync'))
  }

  return (
    <SettingsSection id="agents">
      <div className="flex flex-col gap-4 px-3 py-3">
        <div className="rounded-2xl bg-surface">
          <AgentsKoreLink connection={cloud.connection} onSetUp={setUpCloud} />
        </div>
        <AgentList
          className="rounded-2xl bg-surface p-1.5"
          agents={cloud.agents}
          codingDetail="On this Mac"
          codingConnected={(app) => local.stateOf(app) === 'connected'}
          onOpen={setTarget}
        />
      </div>
      <AgentsConnectDialog
        target={target}
        onOpenChange={(open) => {
          if (!open) {
            setTarget(null)
          }
        }}
        cloud={cloud}
        local={local}
        onSetUpCloud={setUpCloud}
      />
    </SettingsSection>
  )
}

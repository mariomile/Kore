import type { ReactElement } from 'react'
import {
  AgentRow,
  CLOUD_AGENTS,
  ConnectedPill,
  grantsOf,
  MAC_AGENTS,
} from '@/components/settings/agent-destinations'
import { AgentsKoreLink } from '@/components/settings/agents-kore-link'
import { useKoreCloudAgents } from '@/components/settings/use-kore-cloud-agents'
import { SettingsGroup } from '@/mobile/settings-list'
import { useGraph } from '@/providers/graph-provider'

/**
 * The iPhone Agents page: the Mac's page in the phone's language. The Kore
 * link on top to copy into any app, then the same list with whether each
 * agent has Kore. Agents are added from the Mac, which holds Kore Cloud's
 * owner key; Claude on the iPhone then has Kore too.
 */
export function MobileAgentsGroup(): ReactElement | null {
  const { graph } = useGraph()
  if (graph === null) {
    return null
  }
  return <MobileAgents graphRoot={graph.root} />
}

function MobileAgents({ graphRoot }: { graphRoot: string }): ReactElement {
  const { connection, agents } = useKoreCloudAgents(graphRoot)
  return (
    <>
      {connection !== undefined ? (
        <SettingsGroup>
          <AgentsKoreLink connection={connection} />
        </SettingsGroup>
      ) : null}
      <SettingsGroup
        header="Add Kore to"
        footer="Add them from Kore on your Mac, which holds your key. Claude on your iPhone then has your notes too."
      >
        <ul className="flex flex-col p-1">
          {CLOUD_AGENTS.map((agent) => (
            <AgentRow
              key={agent.id}
              name={agent.name}
              detail={agent.where}
              path={agent.path}
              action={grantsOf(agent, agents).length > 0 ? <ConnectedPill /> : undefined}
            />
          ))}
          {MAC_AGENTS.map((app) => (
            <AgentRow key={app.id} name={app.name} detail="On your Mac" path={app.path} />
          ))}
        </ul>
      </SettingsGroup>
    </>
  )
}

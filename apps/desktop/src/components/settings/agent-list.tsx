import type { ReactElement } from 'react'
import type { KoreCloudAgent } from '@kore/core'
import {
  AgentRow,
  CLOUD_AGENTS,
  codingGrantsOf,
  grantsOf,
  MAC_AGENTS,
  unknownAgents,
  type MacAgent,
} from './agent-destinations'
import type { ConnectTarget } from './agent-connect-steps'

/**
 * The one list of Connect Agents, the same on the Mac and the iPhone: the
 * agents on the web and Instinct, the coding agents, the agents Kore Cloud
 * let in under a name Kore doesn't know, and any other app. Every row opens
 * its connect sheet.
 */
export function AgentList({
  agents,
  codingDetail,
  codingConnected,
  onOpen,
  className,
}: {
  /** Kore Cloud's connected agents; null while unknown. */
  agents: readonly KoreCloudAgent[] | null
  /** The line under a coding agent: where it runs. */
  codingDetail: string
  /** Whether a coding agent has Kore other than through Kore Cloud (its config on this Mac). */
  codingConnected?: (app: MacAgent) => boolean
  onOpen: (target: ConnectTarget) => void
  className?: string
}): ReactElement {
  return (
    <ul className={className}>
      {CLOUD_AGENTS.map((agent) => (
        <AgentRow
          key={agent.id}
          name={agent.name}
          detail={agent.where}
          path={agent.path}
          connected={grantsOf(agent, agents).length > 0}
          onPress={() => onOpen({ kind: 'agent', agent })}
        />
      ))}
      {MAC_AGENTS.map((app) => (
        <AgentRow
          key={app.id}
          name={app.name}
          detail={codingDetail}
          path={app.path}
          connected={codingGrantsOf(app, agents).length > 0 || (codingConnected?.(app) ?? false)}
          onPress={() => onOpen({ kind: 'coding', app })}
        />
      ))}
      {unknownAgents(agents).map((agent) => (
        <AgentRow
          key={agent.id}
          name={agent.name}
          detail={agent.access === 'read' ? 'Reads your notes' : 'Reads and writes'}
          path={null}
          connected
          onPress={() => onOpen({ kind: 'granted', agent })}
        />
      ))}
      <AgentRow
        name="Any other app"
        detail="Anything that takes an MCP server"
        path={null}
        connected={false}
        onPress={() => onOpen({ kind: 'other' })}
      />
    </ul>
  )
}

import type { ReactElement } from 'react'
import { AgentRow, WEB_AGENTS } from '@/components/settings/agent-destinations'
import { SettingsGroup } from '@/mobile/settings-list'

/**
 * The iPhone Agents page's "Add Kore to": the same agents, marks and
 * words as the Mac's cards, as rows without Connect. Agents are connected from the Mac, which holds Kore
 * Cloud's owner key, and Claude on the iPhone then has Kore too.
 */
export function MobileAgentsGroup(): ReactElement {
  return (
    <SettingsGroup
      header="Add Kore to"
      footer="Connect them from Kore on your Mac. Claude on your iPhone then has your notes too."
    >
      <div className="flex flex-col gap-1 px-4 py-2">
        {WEB_AGENTS.map((agent) => (
          <AgentRow key={agent.id} name={agent.name} detail={agent.where} path={agent.path} />
        ))}
      </div>
    </SettingsGroup>
  )
}

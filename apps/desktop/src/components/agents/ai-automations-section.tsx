import type { ReactElement } from 'react'
import { SettingsSection } from '@/components/settings/section'
import { AgentRoutinesSection } from './agent-routines-section'
import { useAgentProfiles } from './use-agent-profiles'

/** Settings → AI in Kore → Automations: the scheduled runs, with the personalities they can run as. */
export function AiAutomationsSection(): ReactElement {
  const { profiles } = useAgentProfiles()
  return (
    <SettingsSection id="ai-automations">
      <AgentRoutinesSection profiles={profiles} />
    </SettingsSection>
  )
}

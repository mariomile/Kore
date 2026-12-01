import type { ReactElement } from 'react'
import { isMacosDesktop } from '@/lib/platform'
import { settingsRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { useGraph } from '@/providers/graph-provider'
import { AgentsKoreCloudField } from './agents-kore-cloud-field'
import { SettingsSection } from './section'

/**
 * Settings → Sync → Kore Cloud: instant sync between devices through the
 * user's own Cloudflare account, which is also how agents on the web reach
 * the vault when this Mac is off. macOS desktop only (the iPhone joins by
 * pairing, not from Settings).
 */
export function KoreCloudSection(): ReactElement | null {
  const { graph } = useGraph()
  const { navigate } = useRouter()
  if (!isMacosDesktop || graph === null) {
    return null
  }
  return (
    <SettingsSection id="kore-cloud">
      <AgentsKoreCloudField
        graphName={graph.name}
        graphRoot={graph.root}
        generation={graph.generation}
        onOpenAgents={() => navigate(settingsRoute('agents'))}
      />
    </SettingsSection>
  )
}

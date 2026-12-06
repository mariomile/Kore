import { readVaultSettings } from '../connectors/vault-settings'
import { errorMessage } from '../errors'
import { readObsidianConfig } from './commands'
import { withVaultDailySetup } from './daily-setup'
import {
  DEFAULT_VAULT_LAYOUT,
  setVaultLayout,
  vaultLayoutFromObsidian,
  type VaultLayout,
} from './vault-layout'

/**
 * Read the open graph's `.obsidian` settings and `.kore.json`, and install
 * the layout they declare (Kore's own when there are none; see
 * `daily-setup.ts` for where the daily notes come from). Call once per
 * graph open, before the index syncs or any daily route resolves. Never
 * rejects: a failed read keeps Kore's default layout rather than blocking
 * the open.
 */
export async function loadVaultLayout(generation: number): Promise<VaultLayout> {
  let layout = DEFAULT_VAULT_LAYOUT
  try {
    const [obsidian, vault] = await Promise.all([
      readObsidianConfig(generation),
      readVaultSettings(generation).catch((cause: unknown) => {
        console.error('vault layout: could not read .kore.json:', errorMessage(cause))
        return null
      }),
    ])
    layout = await withVaultDailySetup(vaultLayoutFromObsidian(obsidian), vault, generation)
  } catch (cause) {
    console.error('vault layout: could not read the vault settings:', errorMessage(cause))
  }
  setVaultLayout(layout)
  return layout
}

import type { ReactElement } from 'react'
import { dailyPath, getVaultLayout } from '@kore/core'
import { useToday } from '@/lib/use-today'
import { SettingsGroup, SettingsNavRow } from '@/mobile/settings-list'

/**
 * MOCK (look review only, nothing is saved): the iPhone face of Settings →
 * Daily notes. Each row will open a sheet to override what Kore found.
 */
export function MobileDailyNotesGroup(): ReactElement {
  const layout = getVaultLayout()
  const today = dailyPath(useToday())
  const source = layout.obsidian ? 'Obsidian' : 'Kore'
  return (
    <SettingsGroup
      header="Daily notes"
      footer={`Found in this vault’s ${source} settings. Today: ${today}`}
    >
      <SettingsNavRow
        label="Folder"
        value={layout.dailyFolder === '' ? 'Vault root' : layout.dailyFolder}
        onPress={() => {}}
      />
      <SettingsNavRow label="File name" value={layout.dailyFormat} onPress={() => {}} />
    </SettingsGroup>
  )
}

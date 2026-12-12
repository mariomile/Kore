import type { ReactElement } from 'react'
import { LINK_SITE_ROWS, LOOK_ITEMS } from '@/components/settings/links-section'
import { SettingsChipsRow, SettingsGroup } from '@/mobile/settings-list'
import { useSettings } from '@/providers/settings-provider'

/**
 * Settings, Writing, Links on iPhone: the look a pasted web address takes by
 * site, the same three choices as the Mac's Links card and Kore Native's.
 */
export function MobileLinksGroup(): ReactElement {
  const { settings, updateSettings } = useSettings()
  return (
    <SettingsGroup
      header="Links"
      footer="How a link you paste on its own line reads. Hold any link to change it."
    >
      {LINK_SITE_ROWS.map(({ site, key, label }) => (
        <SettingsChipsRow
          key={site}
          label={label}
          value={settings[key]}
          options={LOOK_ITEMS}
          onChange={(look) => updateSettings({ [key]: look })}
        />
      ))}
    </SettingsGroup>
  )
}

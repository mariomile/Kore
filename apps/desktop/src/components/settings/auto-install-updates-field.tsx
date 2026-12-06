import type { ReactElement } from 'react'
import { useSettings } from '@/providers/settings-provider'
import { SettingsSwitchField } from './switch-field'

/**
 * Settings → About: whether a found update downloads and installs in the
 * background (on by default). Off brings back the explicit Install step.
 */
export function AutoInstallUpdatesField(): ReactElement {
  const { settings, updateSettings } = useSettings()
  return (
    <SettingsSwitchField
      legend="Install updates automatically"
      description="New versions install in the background and open on next launch."
      checked={settings.autoInstallUpdates}
      onCheckedChange={(autoInstallUpdates) => updateSettings({ autoInstallUpdates })}
    />
  )
}

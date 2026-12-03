import type { ReactElement } from 'react'
import { useAppVersion } from '@/hooks/use-app-version'
import { useUpdate } from '@/providers/update-provider'
import { AutoInstallUpdatesField } from './auto-install-updates-field'
import { MemoryField } from './memory-field'
import { SettingsSection } from './section'
import { UpdateField } from './update-field'

export function AboutSection(): ReactElement {
  const version = useAppVersion()
  const { supported } = useUpdate()
  return (
    <SettingsSection id="about">
      <div className="flex items-center justify-between gap-4 px-4 py-3.5">
        <div className="min-w-0">
          <div className="text-sm font-medium text-text">Kore</div>
        </div>
        <span className="shrink-0 text-sm text-text-secondary">
          {version !== null ? `v${version}` : '—'}
        </span>
      </div>
      {supported ? (
        <>
          <UpdateField />
          <AutoInstallUpdatesField />
        </>
      ) : null}
      <MemoryField />
    </SettingsSection>
  )
}

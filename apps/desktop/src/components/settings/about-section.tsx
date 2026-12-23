import type { ReactElement } from 'react'
import { APP_NAME } from '@/lib/app-name'
import { Sparkles } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { openWhatsNew } from '@/components/whats-new/whats-new-store'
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
          <div className="text-sm font-medium text-text">{APP_NAME}</div>
        </div>
        <div className="flex shrink-0 items-center gap-3">
          <span className="text-sm text-text-secondary tabular-nums">
            {version !== null ? `v${version}` : '—'}
          </span>
          <Button
            type="button"
            variant="outline"
            size="sm"
            onClick={() => {
              openWhatsNew()
            }}
            className="text-text-secondary"
          >
            <Sparkles aria-hidden />
            What’s new
          </Button>
        </div>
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

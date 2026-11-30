import { useState, type ReactElement } from 'react'
import type { SyncPrimary } from '@kore/core'
import { useSyncControls } from '@/providers/sync-controls'
import { SettingsSection } from './section'
import { settingsSectionDomId } from './sections'
import {
  AddDeviceDialog,
  SyncDeviceList,
  SyncMethodTiles,
  SyncStatusHero,
  SyncStorageMeter,
} from './sync-overview'

/** Where each way to sync is set up, further down the Sync page. */
const SETUP_SECTION = { 'kore-cloud': 'kore-cloud', github: 'sync', icloud: 'sync' } as const

function scrollToSetup(method: Exclude<SyncPrimary, 'off'>): void {
  document
    .getElementById(settingsSectionDomId(SETUP_SECTION[method]))
    ?.scrollIntoView({ behavior: 'smooth', block: 'start' })
}

/**
 * Settings → Sync → Status: the state at a glance, the "Sync with" choice,
 * and on Kore Cloud every device (Add iPhone for the owner) and the space used.
 */
export function SyncOverviewSection(): ReactElement | null {
  const sync = useSyncControls()
  const [adding, setAdding] = useState(false)
  if (sync === null) {
    return null
  }
  return (
    <SettingsSection id="sync-overview">
      <div className="flex flex-col gap-5 px-4 py-3">
        <SyncStatusHero
          primary={sync.primary}
          status={sync.status}
          onConfirmDeletions={() => void sync.confirmDeletions()}
        />
        <SyncMethodTiles
          primary={sync.primary}
          onPick={(method) => method !== sync.primary && scrollToSetup(method)}
        />
        {sync.devices !== null ? (
          <div className="flex flex-col gap-2">
            <span className="text-[13px] font-medium text-text-muted">Devices</span>
            <SyncDeviceList
              devices={sync.devices}
              {...(sync.primary === 'kore-cloud' ? { onAdd: () => setAdding(true) } : {})}
            />
          </div>
        ) : null}
        {sync.storage !== null ? <SyncStorageMeter storage={sync.storage} /> : null}
      </div>
      <AddDeviceDialog open={adding} onOpenChange={setAdding} startPairing={sync.startPairing} />
    </SettingsSection>
  )
}

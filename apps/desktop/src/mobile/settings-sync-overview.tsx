import type { ReactElement } from 'react'
import {
  SyncDeviceList,
  SyncMethodTiles,
  SyncStatusHero,
} from '@/components/settings/sync-overview'
import { SyncStorageMeter } from '@/components/settings/sync-storage-meter'
import { SettingsGroup } from '@/mobile/settings-list'
import { useSyncControls } from '@/providers/sync-controls'

/** The GitHub group's anchor on the iPhone Sync page, where the GitHub tile leads. */
export const MOBILE_GITHUB_SYNC_ANCHOR = 'mobile-sync-github'

/**
 * The top of the iPhone Sync page, the same pieces as the Mac's: the state
 * hero and the "Sync with" tiles on the page itself, then the devices and
 * space in a card. Kore Cloud is set up, and iPhones added, from the Mac.
 */
export function MobileSyncOverview(): ReactElement | null {
  const sync = useSyncControls()
  if (sync === null) {
    return null
  }
  return (
    <>
      <div className="flex flex-col gap-5 px-1">
        <SyncStatusHero
          primary={sync.primary}
          status={sync.status}
          onConfirmDeletions={() => void sync.confirmDeletions()}
        />
        <SyncMethodTiles
          primary={sync.primary}
          canPick={(method) => method === 'github'}
          onPick={() =>
            document
              .getElementById(MOBILE_GITHUB_SYNC_ANCHOR)
              ?.scrollIntoView({ behavior: 'smooth', block: 'start' })
          }
        />
      </div>
      {sync.devices !== null ? (
        <SettingsGroup header="Devices" footer="Add an iPhone from Kore on your Mac.">
          <div className="flex flex-col gap-4 px-4 py-3">
            <SyncDeviceList devices={sync.devices} />
            {sync.storage !== null ? (
              <SyncStorageMeter storage={sync.storage} files={sync.files} />
            ) : null}
          </div>
        </SettingsGroup>
      ) : null}
    </>
  )
}

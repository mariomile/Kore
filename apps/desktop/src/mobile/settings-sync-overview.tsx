import { useState, type ReactElement } from 'react'
import { errorMessage } from '@kore/core'
import {
  SyncDeviceList,
  SyncMethodTiles,
  SyncStatusHero,
} from '@/components/settings/sync-overview'
import { SyncStorageMeter } from '@/components/settings/sync-storage-meter'
import { InlineAlert } from '@/components/inline-alert'
import { SettingsGroup } from '@/mobile/settings-list'
import { useCloudSync } from '@/providers/cloud-sync-provider'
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
  const cloud = useCloudSync()
  const [moveError, setMoveError] = useState<string | null>(null)
  if (sync === null) {
    return null
  }
  const moveToPhoneVault = (): void => {
    setMoveError(null)
    cloud?.moveToPhoneVault().catch((cause: unknown) => setMoveError(errorMessage(cause)))
  }
  return (
    <>
      <div className="flex flex-col gap-5 px-1">
        <SyncStatusHero
          primary={sync.primary}
          status={sync.status}
          onConfirmDeletions={() => void sync.confirmDeletions()}
          onMoveToPhoneVault={moveToPhoneVault}
        />
        {moveError !== null ? <InlineAlert tone="error">{moveError}</InlineAlert> : null}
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

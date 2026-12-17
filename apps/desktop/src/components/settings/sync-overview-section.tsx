import { useEffect, useState, type ReactElement } from 'react'
import { errorMessage, type SyncPrimary } from '@kore/core'
import { InlineAlert } from '@/components/inline-alert'
import { useSyncControls } from '@/providers/sync-controls'
import { SettingsSection } from './section'
import { settingsSectionDomId } from './sections'
import { AddDeviceDialog, SyncDeviceList, SyncMethodTiles, SyncStatusHero } from './sync-overview'
import { SyncStorageMeter } from './sync-storage-meter'

/** How often the device list is asked for again while the pairing code shows. */
const PAIRING_REFRESH_MS = 3_000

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
  // The device ids listed when Add iPhone opened (null while it is closed):
  // a device outside them is the iPhone that just joined.
  const [known, setKnown] = useState<ReadonlySet<string | null> | null>(null)
  const adding = known !== null
  const [removeError, setRemoveError] = useState<string | null>(null)
  const refreshDevices = sync?.refreshDevices
  useEffect(() => {
    if (!adding || refreshDevices === undefined) {
      return
    }
    const timer = window.setInterval(refreshDevices, PAIRING_REFRESH_MS)
    return () => window.clearInterval(timer)
  }, [adding, refreshDevices])
  if (sync === null) {
    return null
  }
  const { devices, removeDevice } = sync
  const joined = known === null ? null : (devices?.find((device) => !known.has(device.id)) ?? null)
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
        {devices !== null ? (
          <div className="flex flex-col gap-2">
            <span className="text-[13px] font-medium text-text-muted">Devices</span>
            <SyncDeviceList
              devices={devices}
              {...(sync.primary === 'kore-cloud'
                ? { onAdd: () => setKnown(new Set(devices.map((device) => device.id))) }
                : {})}
              {...(removeDevice !== null
                ? {
                    onRemove: ({ id }) => {
                      setRemoveError(null)
                      removeDevice(id).catch((caught: unknown) =>
                        setRemoveError(errorMessage(caught)),
                      )
                    },
                  }
                : {})}
            />
            {removeError !== null ? <InlineAlert tone="error">{removeError}</InlineAlert> : null}
          </div>
        ) : null}
        {sync.storage !== null ? (
          <SyncStorageMeter storage={sync.storage} files={sync.files} />
        ) : null}
      </div>
      <AddDeviceDialog
        open={adding}
        onOpenChange={(open) => {
          if (!open) {
            setKnown(null)
            sync.refreshDevices()
          }
        }}
        startPairing={sync.startPairing}
        joined={joined}
      />
    </SettingsSection>
  )
}

import { useCallback, useEffect, useMemo, useState } from 'react'
import {
  isICloudRoot,
  KoreCloud,
  choosePrimary,
  PHONE_VAULT_IN_ICLOUD,
  cloudOverviewStatus,
  gitOverviewStatus,
  overviewDevices,
  pairingLink,
  type KoreCloudAccess,
  type SyncControls,
  type SyncDevice,
  type SyncFiles,
  type SyncStorage,
} from '@kore/core'
import { providerFetch } from '@/lib/provider-fetch'
import { windowInUse } from '@/lib/window-in-use'
import { useCloudSync } from '@/providers/cloud-sync-provider'
import { useGraph } from '@/providers/graph-provider'
import { useSyncContext } from '@/providers/sync-provider'

/**
 * How often the device list is asked for again while Settings shows it and
 * the window is in use ({@link windowInUse}); focusing it refreshes at once.
 */
const DEVICES_REFRESH_MS = 30_000

/**
 * What Settings → Sync reads and does (Plan 34, slice 4), over the providers
 * that already run sync: Kore Cloud ({@link useCloudSync}), GitHub
 * ({@link useSyncContext}) and iCloud Drive (a vault stored there). The rules
 * (which system is primary, how each status reads) are core's; this hook only
 * composes them. Null outside an open vault.
 */
export function useSyncControls(): SyncControls | null {
  const { graph } = useGraph()
  const cloud = useCloudSync()
  const git = useSyncContext()
  const access = cloud?.access ?? null
  // Tagged with the access it was fetched for, so a stale list never shows.
  const [fetched, setFetched] = useState<{
    access: KoreCloudAccess
    devices: SyncDevice[]
    storage: SyncStorage | null
    files: SyncFiles | null
  } | null>(null)
  const fleet = fetched !== null && fetched.access === access ? fetched : null
  // Bumped to ask for the list again: by Settings while an iPhone pairs, and
  // on a timer and on focus, so a device added elsewhere shows up by itself.
  const [round, setRound] = useState(0)
  const refreshDevices = useCallback(() => setRound((value) => value + 1), [])

  useEffect(() => {
    if (access === null) {
      return
    }
    const timer = window.setInterval(() => {
      if (windowInUse()) {
        refreshDevices()
      }
    }, DEVICES_REFRESH_MS)
    window.addEventListener('focus', refreshDevices)
    return () => {
      window.clearInterval(timer)
      window.removeEventListener('focus', refreshDevices)
    }
  }, [access, refreshDevices])

  useEffect(() => {
    if (access === null) {
      return
    }
    let cancelled = false
    void koreCloud(access)
      .devices()
      .then((answer) => {
        if (!cancelled) {
          setFetched({
            access,
            devices: overviewDevices(answer.devices, access, Date.now()),
            storage: answer.storage,
            files: answer.files ?? null,
          })
        }
      })
      .catch((cause: unknown) => {
        // A Worker older than 0.4.0 has no /devices: Settings shows no list.
        console.warn('Kore Cloud devices unavailable:', cause)
      })
    return () => {
      cancelled = true
    }
  }, [access, round])

  const { primary, status } = useSyncState()

  const startPairing = useCallback(async () => {
    if (access?.role !== 'owner') {
      throw new Error('Only the Mac that set up Kore Cloud can add a device.')
    }
    const { code, expiresAt } = await koreCloud(access).startPairing()
    return { payload: pairingLink({ url: access.url, code }), expiresAt: Date.parse(expiresAt) }
  }, [access])

  const removeDevice = useCallback(
    async (id: string) => {
      if (access?.role !== 'owner') {
        throw new Error('Only the Mac that set up Kore Cloud can remove a device.')
      }
      await koreCloud(access).removeDevice(id)
      refreshDevices()
    },
    [access, refreshDevices],
  )

  return useMemo(() => {
    if (graph === null) {
      return null
    }
    return {
      primary,
      status,
      devices: fleet?.devices ?? null,
      storage: fleet?.storage ?? null,
      files: fleet?.files ?? null,
      backups: { githubMirror: null },
      setPrimary: async (next) => {
        if (next !== primary) {
          throw new Error('Switching the sync method is not available yet.')
        }
      },
      confirmDeletions: async () => {
        await (primary === 'kore-cloud' ? cloud?.confirmDeletions() : git?.confirmDeletions())
      },
      startPairing,
      removeDevice: access?.role === 'owner' ? removeDevice : null,
      refreshDevices,
      connectLink: async () => {
        throw new Error('Connect links for agents are not available yet.')
      },
    }
  }, [
    graph,
    primary,
    status,
    cloud,
    git,
    fleet,
    access,
    startPairing,
    removeDevice,
    refreshDevices,
  ])
}

/**
 * Which system carries this vault and how it is doing, without the Worker
 * round trips {@link useSyncControls} makes for devices: what a Settings row
 * needs to say "Kore Cloud" or "Off".
 */
export function useSyncState(): Pick<SyncControls, 'primary' | 'status'> {
  const { graph } = useGraph()
  const cloud = useCloudSync()
  const backup = useSyncContext()?.backup ?? null
  const primary = choosePrimary({
    koreCloud: (cloud?.access ?? null) !== null,
    github: backup?.phase === 'connected',
    icloud: graph !== null && isICloudRoot(graph.root),
  })
  let status: SyncControls['status'] = null
  if (primary === 'kore-cloud' && cloud?.needsPhoneVault === true) {
    status = PHONE_VAULT_IN_ICLOUD
  } else if (primary === 'kore-cloud' && cloud?.status != null) {
    status = cloudOverviewStatus(cloud.status, null)
  } else if (primary === 'github' && backup?.phase === 'connected') {
    status = gitOverviewStatus(backup.status)
  }
  return { primary, status }
}

function koreCloud(access: KoreCloudAccess): KoreCloud {
  return new KoreCloud(access.url, access.key, providerFetch)
}

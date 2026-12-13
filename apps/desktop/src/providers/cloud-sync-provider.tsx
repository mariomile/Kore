import {
  createContext,
  use,
  useCallback,
  useMemo,
  useRef,
  useState,
  type ReactElement,
  type ReactNode,
} from 'react'
import {
  KoreCloud,
  koreCloudCanSyncPhoneVault,
  loadKoreCloudAccessForVault,
  mobileStorageLocal,
  moveKoreCloudToVault,
  refreshKoreCloudPlan,
  refreshKoreCloudWorker,
  startVaultCloudSync,
  type CloudSyncStatus,
  type GraphInfo,
  type KoreCloudAccess,
  type VaultCloudSync,
  type WorkerRefresh,
} from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useMainWindowEffect } from '@/hooks/use-main-window-effect'
import { setCloudFlusher } from '@/lib/cloud-flush'
import { indexedDbCloudSyncState } from '@/lib/cloud-sync-state'
import { loadKoreCloudWorker } from '@/lib/kore-cloud-bundle'
import { isNativeShell } from '@/lib/platform'
import { isMobileSurface } from '@/lib/platform-surface'
import { providerFetch } from '@/lib/provider-fetch'
import { useGraph } from '@/providers/graph-provider'

/**
 * Two-way sync of the open vault with its Kore Cloud (Plan 34, slices 3-4),
 * in the main window, alongside git sync: on the Mac that set Kore Cloud up
 * (owner key) and on a phone that joined with a pairing code (device key).
 * Mounts nothing until Kore Cloud is on for this vault; `restart` picks up an
 * activation, a pairing or a forget.
 */

interface CloudSyncContextValue {
  /** How this app reaches Kore Cloud for the open vault; null while it is off. */
  access: KoreCloudAccess | null
  /** Null while Kore Cloud is off for this vault. */
  status: CloudSyncStatus | null
  /**
   * On the Mac that set Kore Cloud up: whether its Worker matches the one
   * this app ships (checked, and updated when it can be, once per start).
   * Null on a paired device and until the check finishes.
   */
  workerRefresh: WorkerRefresh | null
  confirmDeletions: () => Promise<void>
  /** This vault's Kore Cloud, for its history and trash; null while it is off. */
  client: KoreCloud | null
  /**
   * Say why the app is about to write a note (a restore), before writing it,
   * so Kore Cloud keeps the text the write replaces. Does nothing while sync is off.
   */
  noteReason: (path: string, why: string) => void
  /**
   * True on a phone whose Kore Cloud is set up for a vault in iCloud Drive:
   * sync stays off there (see `koreCloudCanSyncPhoneVault`) until
   * {@link CloudSyncContextValue.moveToPhoneVault} moves it to the phone.
   */
  needsPhoneVault: boolean
  /** Point Kore Cloud at this phone's own vault and open it; Kore Cloud fills it. */
  moveToPhoneVault: () => Promise<void>
  restart: () => void
}

const CloudSyncContext = createContext<CloudSyncContextValue | null>(null)

function windowInUse(): boolean {
  return document.visibilityState === 'visible' && document.hasFocus()
}

export function CloudSyncProvider({
  graph,
  children,
}: {
  graph: GraphInfo
  children: ReactNode
}): ReactElement {
  const { indexGeneration, completeOnboarding } = useGraph()
  const bridgeReady = useBridgeReady()
  const [status, setStatus] = useState<CloudSyncStatus | null>(null)
  const [access, setAccess] = useState<KoreCloudAccess | null>(null)
  const [workerRefresh, setWorkerRefresh] = useState<WorkerRefresh | null>(null)
  const [needsPhoneVault, setNeedsPhoneVault] = useState(false)
  const [epoch, setEpoch] = useState(0)
  const running = useRef<VaultCloudSync | null>(null)

  useMainWindowEffect(() => {
    if (!bridgeReady) {
      return
    }
    if (!isNativeShell()) {
      // The dev harness reads a local Worker without syncing (`dev/kore-cloud-demo.ts`).
      if (import.meta.env.DEV) {
        void import('@/dev/kore-cloud-demo').then(({ devCloudAccess }) => {
          setAccess(devCloudAccess())
        })
      }
      return
    }
    let cancelled = false
    let sync: VaultCloudSync | null = null
    void (async () => {
      const found = await loadKoreCloudAccessForVault(graph.root).catch(() => null)
      if (cancelled || found === null) {
        setStatus(null)
        setAccess(null)
        setWorkerRefresh(null)
        setNeedsPhoneVault(false)
        return
      }
      setAccess(found)
      const blocked = isMobileSurface() && !koreCloudCanSyncPhoneVault(found.vaultRoot)
      setNeedsPhoneVault(blocked)
      if (blocked) {
        setStatus(null)
        return
      }
      if (found.role === 'owner') {
        // Alongside sync, not before it: an older Worker still syncs, and an
        // update (about a minute) must not hold the first pull back.
        // Then the plan: only a current Worker stores it, and it sets the
        // space meter's cap after a Cloudflare upgrade.
        void refreshKoreCloudWorker({ fetch: providerFetch, loadBundle: loadKoreCloudWorker })
          .catch(() => null)
          .then(async (refreshed) => {
            if (!cancelled) {
              setWorkerRefresh(refreshed)
            }
            if (refreshed === 'current' || refreshed === 'updated') {
              await refreshKoreCloudPlan({ fetch: providerFetch }).catch((cause: unknown) => {
                console.warn('Kore Cloud plan unavailable:', cause)
              })
            }
          })
      }
      const state = await indexedDbCloudSyncState(found)
      const started = await startVaultCloudSync({
        access: found,
        generation: graph.generation,
        fetch: providerFetch,
        state: state.notes,
        fileState: state.files,
        isActive: windowInUse,
        journalAgentWrites: !isMobileSurface(),
        onStatus: (next) => {
          if (!cancelled) {
            setStatus(next)
          }
        },
      })
      if (cancelled) {
        started.stop()
        return
      }
      sync = started
      running.current = started
      setCloudFlusher(() => started.flushNow())
    })().catch((cause: unknown) => {
      console.error('Kore Cloud sync did not start:', cause)
    })
    return () => {
      cancelled = true
      sync?.stop()
      running.current = null
      setCloudFlusher(null)
    }
  }, [bridgeReady, graph, indexGeneration, epoch])

  const restart = useCallback(() => {
    setEpoch((value) => value + 1)
  }, [])

  const moveToPhoneVault = useCallback(async () => {
    const root = await mobileStorageLocal()
    await moveKoreCloudToVault(root)
    // Opening it remounts the workspace, and this provider starts on it fresh.
    await completeOnboarding('local', root, { seedFirstRun: false })
  }, [completeOnboarding])

  const client = useMemo(
    () => (access === null ? null : new KoreCloud(access.url, access.key, providerFetch)),
    [access],
  )

  const value = useMemo<CloudSyncContextValue>(
    () => ({
      access,
      status,
      workerRefresh,
      confirmDeletions: async () => {
        await running.current?.confirmDeletions()
      },
      client,
      noteReason: (path, why) => {
        running.current?.noteReason(path, why)
      },
      needsPhoneVault,
      moveToPhoneVault,
      restart,
    }),
    [access, status, workerRefresh, client, needsPhoneVault, moveToPhoneVault, restart],
  )

  return <CloudSyncContext value={value}>{children}</CloudSyncContext>
}

/** Kore Cloud sync state, or null outside a {@link CloudSyncProvider}. */
export function useCloudSync(): CloudSyncContextValue | null {
  return use(CloudSyncContext)
}

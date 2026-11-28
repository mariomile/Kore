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
  loadKoreCloud,
  startVaultCloudSync,
  type CloudSyncStatus,
  type GraphInfo,
  type VaultCloudSync,
} from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useMainWindowEffect } from '@/hooks/use-main-window-effect'
import { indexedDbCloudSyncState } from '@/lib/cloud-sync-state'
import { isMacosDesktop } from '@/lib/platform'
import { providerFetch } from '@/lib/provider-fetch'
import { useGraph } from '@/providers/graph-provider'

/**
 * Two-way sync of the open vault with its Kore Cloud (Plan 34, slice 3), on
 * the Mac's main window only, alongside git sync. Mounts nothing until Kore
 * Cloud is on for this vault; `restart` picks up an activation or a forget.
 */

interface CloudSyncContextValue {
  /** Null while Kore Cloud is off for this vault. */
  status: CloudSyncStatus | null
  confirmDeletions: () => Promise<void>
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
  const { indexGeneration } = useGraph()
  const bridgeReady = useBridgeReady()
  const [status, setStatus] = useState<CloudSyncStatus | null>(null)
  const [epoch, setEpoch] = useState(0)
  const running = useRef<VaultCloudSync | null>(null)

  useMainWindowEffect(() => {
    if (!bridgeReady || !isMacosDesktop) {
      return
    }
    let cancelled = false
    let sync: VaultCloudSync | null = null
    void (async () => {
      const stored = await loadKoreCloud().catch(() => null)
      if (cancelled || stored === null || stored.vaultRoot !== graph.root) {
        setStatus(null)
        return
      }
      const state = await indexedDbCloudSyncState(stored)
      const started = await startVaultCloudSync({
        stored,
        generation: graph.generation,
        fetch: providerFetch,
        state,
        isActive: windowInUse,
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
    })().catch((cause: unknown) => {
      console.error('Kore Cloud sync did not start:', cause)
    })
    return () => {
      cancelled = true
      sync?.stop()
      running.current = null
    }
  }, [bridgeReady, graph, indexGeneration, epoch])

  const restart = useCallback(() => {
    setEpoch((value) => value + 1)
  }, [])

  const value = useMemo<CloudSyncContextValue>(
    () => ({
      status,
      confirmDeletions: async () => {
        await running.current?.confirmDeletions()
      },
      restart,
    }),
    [status, restart],
  )

  return <CloudSyncContext value={value}>{children}</CloudSyncContext>
}

/** Kore Cloud sync state, or null outside a {@link CloudSyncProvider}. */
export function useCloudSync(): CloudSyncContextValue | null {
  return use(CloudSyncContext)
}

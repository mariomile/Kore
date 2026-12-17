import { useEffect, useState, type ReactElement } from 'react'
import {
  errorMessage,
  koreCloudCanSyncPhoneVault,
  mobileStorageLocal,
  pairKoreCloud,
  parsePairingLink,
  subscribeOpenedUrls,
  type GraphInfo,
  type PairingInvite,
} from '@kore/core'
import { InlineAlert } from '@/components/inline-alert'
import { Button } from '@/components/ui/button'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { providerFetch } from '@/lib/provider-fetch'
import { useCloudSync } from '@/providers/cloud-sync-provider'
import { useGraph } from '@/providers/graph-provider'

/**
 * Joining Kore Cloud from the iPhone (Plan 34, slice 4). The Mac shows a QR
 * code; the Camera app opens its `kore://pair` link in Kore, and this sheet
 * asks once before trading the code for this iPhone's own key. From then on
 * {@link CloudSyncProvider} keeps the open vault in sync with Kore Cloud.
 */
export function KoreCloudPairing({ graph }: { graph: GraphInfo }): ReactElement {
  const bridgeReady = useBridgeReady()
  const cloudSync = useCloudSync()
  const { completeOnboarding } = useGraph()
  const [invite, setInvite] = useState<PairingInvite | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    if (!bridgeReady) {
      return
    }
    let unlisten: (() => void) | null = null
    let cancelled = false
    void subscribeOpenedUrls((url) => {
      // A development build may also join a local `wrangler dev` Worker.
      const next = parsePairingLink(url, { allowLoopback: import.meta.env.DEV })
      if (next !== null) {
        setError(null)
        setInvite(next)
      }
    })
      .then((stop) => {
        if (cancelled) {
          stop()
        } else {
          unlisten = stop
        }
      })
      .catch((cause: unknown) => {
        console.error('Listening for pairing links failed:', cause)
      })
    return () => {
      cancelled = true
      unlisten?.()
    }
  }, [bridgeReady])

  const kind = deviceKind()
  const deviceName = kind === 'ipad' ? 'iPad' : 'iPhone'
  // A link for the Kore Cloud this device already syncs with changes nothing.
  const current = cloudSync?.access ?? null
  const alreadyJoined = invite !== null && current !== null && current.url === invite.url
  // Kore Cloud keeps its vault on this device, never in iCloud Drive.
  const leavesICloud = !koreCloudCanSyncPhoneVault(graph.root)

  const connect = async (current: PairingInvite): Promise<void> => {
    setBusy(true)
    setError(null)
    try {
      const vaultRoot = leavesICloud ? await mobileStorageLocal() : graph.root
      await pairKoreCloud({
        invite: current,
        name: deviceName,
        kind,
        vaultRoot,
        fetch: providerFetch,
      })
      setInvite(null)
      if (leavesICloud) {
        // Opening it remounts the workspace; Kore Cloud then fills it.
        await completeOnboarding('local', vaultRoot, { seedFirstRun: false })
      } else {
        cloudSync?.restart()
      }
    } catch (cause) {
      setError(errorMessage(cause))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Drawer
      open={invite !== null}
      onOpenChange={(open) => {
        if (!open && !busy) {
          setInvite(null)
        }
      }}
    >
      <DrawerContent aria-label="Connect to Kore Cloud">
        <DrawerTitle>Connect to Kore Cloud</DrawerTitle>
        <DrawerBody>
          {alreadyJoined ? (
            <>
              <p className="text-[15px] text-text">
                This {deviceName} is already connected to this Kore Cloud and keeps the vault in
                sync. There is nothing to do.
              </p>
              <div className="flex justify-end">
                <Button
                  type="button"
                  size="lg"
                  className="h-11 rounded-full px-5"
                  onClick={() => setInvite(null)}
                >
                  Done
                </Button>
              </div>
            </>
          ) : (
            <>
              <p className="text-[15px] text-text">
                {leavesICloud
                  ? `Your notes will live on this ${deviceName}, outside iCloud Drive, and stay in sync with your Mac and your agents through your Kore Cloud, the moment anything changes.`
                  : `This ${deviceName} will sync this vault with your Mac and your agents through your Kore Cloud, the moment anything changes.`}
              </p>
              <p className="text-xs text-text-muted">
                {current !== null
                  ? `This replaces the Kore Cloud this ${deviceName} syncs with now. `
                  : null}
                Where a note differs, Kore Cloud’s version is kept and this copy moves to the trash,
                so nothing is lost.
              </p>
              {error !== null ? <InlineAlert tone="error">{error}</InlineAlert> : null}
              <div className="flex justify-end gap-2">
                <Button
                  type="button"
                  variant="ghost"
                  size="lg"
                  className="h-11 rounded-full px-5"
                  disabled={busy}
                  onClick={() => setInvite(null)}
                >
                  Not now
                </Button>
                <Button
                  type="button"
                  size="lg"
                  className="h-11 rounded-full px-5"
                  disabled={busy || invite === null}
                  onClick={() => {
                    if (invite !== null) {
                      void connect(invite)
                    }
                  }}
                >
                  {busy ? 'Connecting…' : 'Connect'}
                </Button>
              </div>
            </>
          )}
        </DrawerBody>
      </DrawerContent>
    </Drawer>
  )
}

function deviceKind(): 'iphone' | 'ipad' {
  return /iPad/.test(navigator.userAgent) ? 'ipad' : 'iphone'
}

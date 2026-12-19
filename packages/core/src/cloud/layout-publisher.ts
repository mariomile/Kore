import {
  getVaultLayout,
  isVaultOwnLayout,
  onVaultLayoutChange,
  type VaultLayout,
} from '../graph/vault-layout'

/** The one call the publisher needs from the Kore Cloud client. */
export interface LayoutPublishApi {
  publishLayout(layout: VaultLayout, signal?: AbortSignal): Promise<void>
}

/**
 * Publish the vault's layout for the phones now and whenever it changes
 * (Settings → Daily notes, a reopened graph). Rules:
 * - Only a layout from the vault's own settings ({@link isVaultOwnLayout})
 *   starts publishing: a vault filled by Kore Cloud has neither `.obsidian/`
 *   nor `.kore.json` and must never replace the real layout with defaults.
 *   Once this Mac has published, every later layout follows, so resetting a
 *   custom daily setup reaches the phones too.
 * - One request at a time, latest wins: a slow earlier publish never lands
 *   after a newer one, and the layout is sent again until Kore Cloud holds
 *   the newest.
 * - Stopping aborts the request in flight, so a restarted sync's publish is
 *   never overwritten by an abandoned one.
 * Returns the stop.
 */
export function publishVaultLayout(cloud: LayoutPublishApi): () => void {
  const abort = new AbortController()
  let wanted: VaultLayout | null = null
  let sent: string | null = null
  let sending = false

  async function flush(): Promise<void> {
    if (sending) {
      return
    }
    sending = true
    try {
      while (!abort.signal.aborted && wanted !== null && JSON.stringify(wanted) !== sent) {
        const layout: VaultLayout = wanted
        await cloud.publishLayout(layout, abort.signal)
        sent = JSON.stringify(layout)
      }
    } catch (cause) {
      if (!abort.signal.aborted) {
        console.warn('Kore Cloud: vault layout not published:', cause)
      }
    } finally {
      sending = false
    }
  }

  function publish(layout: VaultLayout): void {
    if (wanted === null && !isVaultOwnLayout(layout)) {
      return
    }
    wanted = layout
    void flush()
  }

  publish(getVaultLayout())
  const unsubscribe = onVaultLayoutChange(publish)
  return () => {
    unsubscribe()
    abort.abort()
  }
}

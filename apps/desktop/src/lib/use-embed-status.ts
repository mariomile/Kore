import { useEffect, useState } from 'react'
import { embedStatus, subscribeEmbedStatus, type EmbedStatus } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'

/**
 * The embedding runtime's live status (Plan 09). Polls once on mount, then
 * tracks `embed:status` events. Without a bridge (`?platform=none`) semantic
 * features stay in `uninitialized` — i.e. invisible. With `active` false it
 * reads nothing (a surface that only needs the status while semantic search
 * is on).
 */
export function useEmbedStatus(active = true): EmbedStatus {
  const [status, setStatus] = useState<EmbedStatus>({ status: 'uninitialized' })
  const bridgeReady = useBridgeReady()

  useEffect(() => {
    if (!bridgeReady || !active) {
      return
    }
    let live = true
    let unlisten: (() => void) | null = null
    // A failed read leaves the status `uninitialized`: semantic features
    // stay invisible rather than surfacing an error.
    void embedStatus()
      .then((current) => {
        if (live) {
          setStatus(current)
        }
      })
      .catch(() => {})
    void subscribeEmbedStatus((next) => {
      if (live) {
        setStatus(next)
      }
    })
      .then((fn) => {
        if (live) {
          unlisten = fn
        } else {
          fn()
        }
      })
      .catch(() => {})
    return () => {
      live = false
      unlisten?.()
    }
  }, [bridgeReady, active])

  return status
}

import { useCallback, useEffect, useRef, useState } from 'react'
import { openUrl } from '@tauri-apps/plugin-opener'
import {
  errorMessage,
  nativeHandoffStatus,
  withdrawNativeHandoff,
  type GraphInfo,
} from '@kore/core'
import { toast } from '@/components/ui/toast'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { packForNative } from '@/lib/native-move'
import type { NativeMoveState } from '@/mobile/native-move-screen'

/** Kore Native's own scheme; no other app answers it. */
const NATIVE_URL = 'korenative://import'
/** iOS says nothing when no app answers a link, so still being here is the sign. */
const OPEN_GRACE_MS = 1_500

export interface NativeMove {
  /** Null while this app is still the one in use. */
  screen: NativeMoveState | null
  /** Until this is false nothing of the vault may mount: it could sync or be edited. */
  deciding: boolean
  openNative: () => void
  retry: () => void
  stay: () => void
}

/**
 * The move to the new iPhone app. Each launch packs everything for it and
 * holds the vault still, until the new app says it has everything (then this
 * app never opens the vault again) or the user goes back to their notes.
 */
export function useNativeMove(graph: GraphInfo | null): NativeMove {
  const bridgeReady = useBridgeReady()
  const [screen, setScreen] = useState<NativeMoveState | null>(null)
  const [stage, setStage] = useState<'deciding' | 'moving' | 'here'>('deciding')

  const checkMoved = useCallback(async (): Promise<boolean> => {
    const { imported } = await nativeHandoffStatus()
    if (imported) {
      setScreen({ phase: 'moved' })
      setStage('moving')
    }
    return imported
  }, [])

  useEffect(() => {
    if (!bridgeReady || stage !== 'deciding') {
      return
    }
    void (async () => {
      const { available, imported } = await nativeHandoffStatus()
      setScreen(imported ? { phase: 'moved' } : available ? { phase: 'preparing' } : null)
      setStage(available ? 'moving' : 'here')
    })().catch((cause: unknown) => {
      console.error('native move unavailable:', cause)
      setStage('here')
    })
  }, [bridgeReady, stage])

  /** The packing under way: one at a time, since each writes the same folder. */
  const pack = useRef<{ stop: () => void; over: Promise<void> }>({
    stop: () => {},
    over: Promise.resolve(),
  })
  const packing = stage === 'moving' && screen?.phase === 'preparing'
  useEffect(() => {
    if (!packing || graph === null) {
      return
    }
    const leaving = new AbortController()
    const over = pack.current.over
      .then(() => packForNative(graph, leaving.signal))
      .catch((cause: unknown) => ({ phase: 'blocked' as const, message: errorMessage(cause) }))
      .then((next) => {
        if (!leaving.signal.aborted) {
          setScreen(next)
        }
      })
    pack.current = { stop: () => leaving.abort(), over }
    return () => leaving.abort()
  }, [packing, graph])

  const waiting = screen?.phase === 'ready'
  useEffect(() => {
    if (!waiting) {
      return
    }
    const onVisible = (): void => {
      if (document.visibilityState === 'visible') {
        checkMoved().catch((cause: unknown) => console.error('native move check failed:', cause))
      }
    }
    document.addEventListener('visibilitychange', onVisible)
    return () => document.removeEventListener('visibilitychange', onVisible)
  }, [waiting, checkMoved])

  const openNative = useCallback(() => {
    void openUrl(NATIVE_URL).catch(() => {})
    setTimeout(() => {
      if (document.visibilityState === 'visible') {
        toast.add({ title: 'Install the new Kore from TestFlight, then come back here.' })
      }
    }, OPEN_GRACE_MS)
  }, [])

  const retry = useCallback(() => setScreen({ phase: 'preparing' }), [])

  const stay = useCallback(() => {
    void (async () => {
      pack.current.stop()
      await pack.current.over
      // Taken back before looking: once it is gone the new app cannot import
      // it, and if it already did, this app is done.
      await withdrawNativeHandoff()
      if (!(await checkMoved())) {
        setScreen(null)
        setStage('here')
      }
    })().catch((cause: unknown) => toast.add({ title: errorMessage(cause), type: 'error' }))
  }, [checkMoved])

  return { screen, deciding: stage === 'deciding', openNative, retry, stay }
}

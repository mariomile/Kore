/**
 * The client end of Kore Cloud's live channel (`apps/cloud/src/live.ts`): a
 * WebSocket that hears `{"seq": n}` the moment any writer changes the vault.
 * It reconnects on its own with a growing delay, keeps itself alive with a
 * ping, and reports whether it is up so the caller can relax its polling.
 */

/** The subprotocol the Worker expects first; the owner or device key goes second. */
export const LIVE_PROTOCOL = 'kore-live'

const PING_MS = 30_000
const FIRST_RETRY_MS = 1_000
const LAST_RETRY_MS = 30_000

export interface LiveChannelOptions {
  /** The Worker's https URL. */
  url: string
  /** The owner key or a paired device's key. */
  key: string
  /** The vault changed (or the channel just opened and may have missed some). */
  onChange: () => void
  onConnected?: (connected: boolean) => void
  /** Injected in tests; the platform's WebSocket otherwise. */
  socket?: (url: string, protocols: string[]) => WebSocket
}

/** Open the channel; the returned function closes it for good. */
export function openLiveChannel(options: LiveChannelOptions): () => void {
  const target = `${options.url.replace(/\/+$/, '').replace(/^http/, 'ws')}/sync/live`
  const connect =
    options.socket ?? ((url: string, protocols: string[]) => new WebSocket(url, protocols))
  let closed = false
  let retryMs = FIRST_RETRY_MS
  let socket: WebSocket | null = null
  let ping: ReturnType<typeof setInterval> | undefined
  let retry: ReturnType<typeof setTimeout> | undefined

  function open(): void {
    if (closed) {
      return
    }
    socket = connect(target, [LIVE_PROTOCOL, options.key])
    socket.addEventListener('open', () => {
      retryMs = FIRST_RETRY_MS
      options.onConnected?.(true)
      options.onChange()
      ping = setInterval(() => socket?.send('ping'), PING_MS)
    })
    socket.addEventListener('message', (event) => {
      if (event.data !== 'pong') {
        options.onChange()
      }
    })
    socket.addEventListener('close', () => {
      clearInterval(ping)
      options.onConnected?.(false)
      if (!closed) {
        retry = setTimeout(open, retryMs)
        retryMs = Math.min(retryMs * 2, LAST_RETRY_MS)
      }
    })
  }

  open()
  return () => {
    closed = true
    clearInterval(ping)
    clearTimeout(retry)
    socket?.close()
  }
}

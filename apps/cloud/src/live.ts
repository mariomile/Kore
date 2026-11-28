import { DurableObject } from 'cloudflare:workers'

/**
 * The vault's live channel: one Durable Object per vault holding a WebSocket
 * for every open Kore window. Each write to the vault sends `{"seq": n}` to
 * all of them, so a device pulls the change the moment it lands instead of
 * on its next poll. Sockets hibernate between messages: an idle connection
 * costs nothing.
 *
 * Browsers cannot set headers on a WebSocket, so the client offers two
 * subprotocols: {@link LIVE_PROTOCOL} and the owner key. The Worker checks
 * the key before the upgrade reaches this object and answers with
 * {@link LIVE_PROTOCOL} alone.
 */

/** The subprotocol the live channel speaks. */
export const LIVE_PROTOCOL = 'kore-live'

/** The one instance per vault. */
export const LIVE_INSTANCE = 'vault'

/** The owner key a client offered as its second subprotocol, or null. */
export function liveKey(request: Request): string | null {
  const offered = (request.headers.get('sec-websocket-protocol') ?? '')
    .split(',')
    .map((part) => part.trim())
  return offered[0] === LIVE_PROTOCOL && offered[1] !== undefined ? offered[1] : null
}

export class VaultLive extends DurableObject {
  override async fetch(): Promise<Response> {
    const { 0: client, 1: server } = new WebSocketPair()
    this.ctx.acceptWebSocket(server)
    return new Response(null, {
      status: 101,
      webSocket: client,
      headers: { 'sec-websocket-protocol': LIVE_PROTOCOL },
    })
  }

  /** Tell every open window that the vault changed up to `seq`. */
  async notify(seq: number): Promise<void> {
    const message = JSON.stringify({ seq })
    for (const socket of this.ctx.getWebSockets()) {
      try {
        socket.send(message)
      } catch {
        // A socket closing right now; its client reconnects and pulls.
      }
    }
  }

  override async webSocketMessage(socket: WebSocket, message: string | ArrayBuffer): Promise<void> {
    // The client's keepalive.
    if (message === 'ping') {
      socket.send('pong')
    }
  }

  override async webSocketClose(socket: WebSocket, code: number, reason: string): Promise<void> {
    socket.close(code, reason)
  }
}

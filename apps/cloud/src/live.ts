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
    // Finish the closing handshake. A client that dropped (network loss, app
    // killed) reports 1006, and 1005 and 1015 are just as reserved: sending
    // one back throws, so answer those with a normal close instead.
    try {
      socket.close(sendableCloseCode(code), reason)
    } catch {
      // Already closed on our side.
    }
  }
}

/**
 * A close code this end may send back: 1000, or 3000-4999, or one of the
 * 1001-1014 codes the spec lets an endpoint send. Reserved codes (1005, 1006,
 * 1015) and anything out of range become a normal close.
 */
export function sendableCloseCode(code: number): number {
  const reserved = code === 1004 || code === 1005 || code === 1006 || code === 1015
  const valid = code === 1000 || (code > 1000 && code < 1015) || (code >= 3000 && code <= 4999)
  return valid && !reserved ? code : 1000
}

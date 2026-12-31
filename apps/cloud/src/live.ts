import { DurableObject } from 'cloudflare:workers'
import { AgentActivity, activityWithFetch, type AgentWrite } from './agent-activity'
import { PushRegistry, apnsConfig, sendWithFetch } from './push'
import type { Env } from './worker'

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
 *
 * It also sends the silent pushes (`push.ts`): a write asks for one with
 * {@link VaultLive.schedulePush}, and its alarm pushes, a moment later, every
 * phone that missed a write, then comes back for any the rate limit held. The
 * same alarm starts, updates and ends an agent's Live Activity on a phone
 * (`agent-activity.ts`), from the one thing this object stores: which agent
 * wrote last, and when.
 */

/** The subprotocol the live channel speaks. */
export const LIVE_PROTOCOL = 'kore-live'

/** How long after a write the pushes go: the rest of its request lands first. */
export const PUSH_DELAY_MS = 1_000

/** Where the newest agent write is kept ({@link AgentWrite}). */
const AGENT_WRITE = 'agent-write'

/** The one instance per vault. */
export const LIVE_INSTANCE = 'vault'

/** The owner key a client offered as its second subprotocol, or null. */
export function liveKey(request: Request): string | null {
  const offered = (request.headers.get('sec-websocket-protocol') ?? '')
    .split(',')
    .map((part) => part.trim())
  return offered[0] === LIVE_PROTOCOL && offered[1] !== undefined ? offered[1] : null
}

export class VaultLive extends DurableObject<Env> {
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
    this.#tell({ seq })
  }

  /** Tell every open window that the types' order or the pins changed (`organization.ts`). */
  async organized(version: number): Promise<void> {
    this.#tell({ organization: version })
  }

  #tell(news: { seq: number } | { organization: number }): void {
    const message = JSON.stringify(news)
    for (const socket of this.ctx.getWebSockets()) {
      try {
        socket.send(message)
      } catch {
        // A socket closing right now; its client reconnects and pulls.
      }
    }
  }

  /**
   * Push the phones that missed a write, soon: one alarm covers a whole
   * burst, and a later one (a trailing push held by the limit) is pulled
   * forward so a phone not held is not kept waiting behind it. `agent` is who
   * wrote over MCP, null for anyone else.
   */
  async schedulePush(agent: string | null = null): Promise<void> {
    if (agent !== null) {
      await this.ctx.storage.put<AgentWrite>(AGENT_WRITE, { agent, at: Date.now() })
    }
    await this.#alarmBy(Date.now() + PUSH_DELAY_MS)
  }

  /** Make sure the alarm rings by `at`: an earlier one is kept, never pushed back. */
  async #alarmBy(at: number): Promise<void> {
    const alarm = await this.ctx.storage.getAlarm()
    if (alarm === null || alarm > at) {
      await this.ctx.storage.setAlarm(at)
    }
  }

  override async alarm(): Promise<void> {
    const config = apnsConfig(this.env)
    if (config === null) {
      return
    }
    const write = await this.ctx.storage.get<AgentWrite>(AGENT_WRITE)
    const outcomes = await Promise.allSettled([
      new PushRegistry(this.env.DB).wake(config, this.env.APNS_SEND ?? sendWithFetch),
      write === undefined
        ? null
        : new AgentActivity(this.env.DB).wake(
            config,
            this.env.ACTIVITY_SEND ?? activityWithFetch,
            write,
          ),
    ])
    // A write during the send may have set a sooner alarm: keep it.
    for (const outcome of outcomes) {
      if (outcome.status === 'fulfilled' && outcome.value !== null) {
        await this.#alarmBy(outcome.value)
      }
    }
    // One kind failing does not stop the other. It is thrown once both are done, so
    // Cloudflare tries again a few times and then leaves it to the next write.
    const failed = outcomes.find((outcome) => outcome.status === 'rejected')
    if (failed !== undefined) {
      throw failed.reason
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

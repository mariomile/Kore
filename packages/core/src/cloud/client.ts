import type { Fetch } from './cloudflare'
import type { CloudPlan, SyncStorage } from './storage-plan'

/** An agent approved on Kore Cloud's consent page. */
export interface KoreCloudAgent {
  id: string
  name: string
  access: 'read' | 'write'
  /** ISO time it was approved. */
  createdAt: string
  /**
   * Where it signed in from (`claude.ai`, `chatgpt.com`, `grok.com`); null
   * for grants from before Worker 0.4.2, and missing from older Workers.
   */
  host?: string | null
}

interface RemoteNote {
  version: number
  source: string | null
}

export type DeviceKind = 'mac' | 'iphone' | 'ipad'

/** A device that syncs with Kore Cloud (see `apps/cloud/src/devices.ts`). */
export interface KoreCloudDevice {
  id: string
  name: string
  kind: DeviceKind
  /** ISO times. */
  createdAt: string
  lastSeenAt: string
}

/** What `GET /devices` answers: the devices and the database's size, split and cap. */
export interface KoreCloudDevices {
  devices: KoreCloudDevice[]
  storage: SyncStorage | null
}

/** One entry of Kore Cloud's change feed; `source: null` is a deletion. */
export interface CloudChange {
  path: string
  source: string | null
  version: number
  seq: number
  /** The agent that wrote it, or null for the owner (this app, the CLI). */
  author: string | null
}

/** A page of the change feed after a cursor. */
export interface CloudChangePage {
  changes: CloudChange[]
  cursor: number
  more: boolean
}

/** One compare-and-swap write: `source: null` deletes. */
export interface CloudWrite {
  path: string
  source: string | null
  /** The version this device last saw; 0 for a note it believes is new. */
  baseVersion: number
  meta?: { title: string; tags: string[]; text: string }
}

/** What Kore Cloud did with one write. */
export type CloudWriteResult =
  | { path: string; status: 'ok'; version: number; seq: number }
  | { path: string; status: 'conflict'; version: number; source: string | null }
  | { path: string; status: 'rejected'; reason: string }

/** Why Kore Cloud held a deletion back (see `MASS_DELETION_REASON` in the Worker). */
export const MASS_DELETION_REASON = 'massDeletion'

/** A push's results; `paused` when deletions wait for the user's yes. */
export interface CloudPushResult {
  results: CloudWriteResult[]
  paused?: { deleted: number; tracked: number }
}

/** The part of {@link KoreCloud} two-way sync needs, so tests can fake it. */
export interface CloudSyncApi {
  changes(since: number, limit?: number): Promise<CloudChangePage>
  push(writes: CloudWrite[], confirmDeletions?: boolean): Promise<CloudPushResult>
}

/**
 * A client for one Kore Cloud Worker, authenticated with the owner key or a
 * paired device's key (sync and the device list only).
 */
export class KoreCloud implements CloudSyncApi {
  readonly #url: string
  readonly #key: string
  readonly #fetch: Fetch

  constructor(url: string, key: string, fetcher: Fetch = fetch) {
    this.#url = url.replace(/\/+$/, '')
    this.#key = key
    this.#fetch = fetcher
  }

  /**
   * Trade a pairing code for this device's own key. Throws a plain-words
   * error when the code expired or was already used.
   */
  static async claim(
    url: string,
    claim: { code: string; name: string; kind: DeviceKind },
    fetcher: Fetch = fetch,
  ): Promise<{ device: KoreCloudDevice; key: string }> {
    let response: Response
    try {
      response = await fetcher(`${url.replace(/\/+$/, '')}/devices/claim`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify(claim),
      })
    } catch (cause) {
      throw new Error(
        `Kore Cloud didn’t answer at ${new URL(url).host}. Check this device is online, then try again.`,
        { cause },
      )
    }
    if (response.status === 410) {
      throw new Error('This code expired or was already used. Show a new one on your Mac.')
    }
    if (!response.ok) {
      throw new Error(`Kore Cloud could not add this device (HTTP ${response.status})`)
    }
    return (await response.json()) as { device: KoreCloudDevice; key: string }
  }

  async #request<T>(path: string, init: RequestInit = {}): Promise<T> {
    const response = await this.#fetch(`${this.#url}${path}`, {
      ...init,
      headers: { authorization: `Bearer ${this.#key}`, 'content-type': 'application/json' },
    })
    if (!response.ok) {
      throw new Error(
        `Kore Cloud ${path}: HTTP ${response.status} ${(await response.text()).slice(0, 300)}`,
      )
    }
    return (await response.json()) as T
  }

  /** The Worker's `/info`, or null while it does not answer yet. */
  async info(): Promise<{ name: string; version: string } | null> {
    try {
      const response = await this.#fetch(`${this.#url}/info`)
      return response.ok ? ((await response.json()) as { name: string; version: string }) : null
    } catch {
      return null
    }
  }

  /** Writes after `since`, oldest first. */
  async changes(since: number, limit = 200): Promise<CloudChangePage> {
    return await this.#request<CloudChangePage>(`/sync/changes?since=${since}&limit=${limit}`)
  }

  /** Every note in Kore Cloud with its version, from the change feed. */
  async notes(): Promise<Map<string, RemoteNote>> {
    const notes = new Map<string, RemoteNote>()
    let since = 0
    for (;;) {
      const page = await this.changes(since, 500)
      for (const change of page.changes) {
        notes.set(change.path, { version: change.version, source: change.source })
      }
      if (!page.more) {
        return notes
      }
      since = page.cursor
    }
  }

  /** Compare-and-swap writes; `confirmDeletions` is the user's yes to a held mass deletion. */
  async push(writes: CloudWrite[], confirmDeletions = false): Promise<CloudPushResult> {
    return await this.#request<CloudPushResult>('/sync/push', {
      method: 'POST',
      body: JSON.stringify({ writes, ...(confirmDeletions ? { confirmDeletions } : {}) }),
    })
  }

  /** A pairing code for a new device (owner key only), valid ten minutes. */
  async startPairing(): Promise<{ code: string; expiresAt: string }> {
    return await this.#request<{ code: string; expiresAt: string }>('/devices/pair', {
      method: 'POST',
    })
  }

  /** The devices that sync this vault, and how much of the database it uses. */
  async devices(): Promise<KoreCloudDevices> {
    return await this.#request<KoreCloudDevices>('/devices')
  }

  /** Tells Kore Cloud the user's Cloudflare plan (owner key only), which sets the space cap. */
  async setPlan(plan: CloudPlan): Promise<void> {
    await this.#request<{ plan: CloudPlan }>('/storage/plan', {
      method: 'PUT',
      body: JSON.stringify({ plan }),
    })
  }

  /** The agents approved on the consent page, newest first. */
  async agents(): Promise<KoreCloudAgent[]> {
    const { agents } = await this.#request<{ agents: KoreCloudAgent[] }>('/agents')
    return agents
  }

  /** Disconnect one agent: its tokens stop working at once. */
  async revokeAgent(id: string): Promise<void> {
    const response = await this.#fetch(`${this.#url}/agents/${encodeURIComponent(id)}`, {
      method: 'DELETE',
      headers: { authorization: `Bearer ${this.#key}` },
    })
    if (!response.ok && response.status !== 404) {
      throw new Error(`Kore Cloud could not disconnect the agent (HTTP ${response.status})`)
    }
  }
}

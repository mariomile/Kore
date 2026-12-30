/**
 * The devices that sync a vault with Kore Cloud (Plan 34, slice 4). The Mac
 * that set Kore Cloud up holds the owner key; every other device (an iPhone)
 * joins with a pairing code the Mac shows as a QR code: single-use, valid
 * ten minutes, exchanged here for that device's own key. A device key opens
 * sync and the live channel, nothing else, and the owner can revoke it.
 *
 * Codes and keys are stored as SHA-256 hashes, so the database never holds a
 * secret that would open the vault.
 */

import { FileStore, filesUsage } from './files'
import { AgentActivity, cleanActivityToken, isActivityTokenKind } from './agent-activity'
import { PushRegistry, cleanPushToken, cleanPushTopic, isPushEnv } from './push'
import { hashSecret, randomSecret } from './secrets'
import { readStorage } from './storage'

/** How long a pairing code works after the Mac shows it. */
export const PAIRING_MINUTES = 10

/** Only update a device's last-seen time this often, to spare D1 writes. */
const SEEN_EVERY_MS = 5 * 60_000

export const DEVICE_KINDS = ['mac', 'iphone', 'ipad'] as const
export type DeviceKind = (typeof DEVICE_KINDS)[number]

export interface Device {
  id: string
  name: string
  kind: DeviceKind
  createdAt: string
  lastSeenAt: string
}

const MAX_DEVICE_NAME = 60

interface DeviceRow {
  id: string
  name: string
  kind: DeviceKind
  created_at: string
  last_seen_at: string
}

function toDevice(row: DeviceRow): Device {
  return {
    id: row.id,
    name: row.name,
    kind: row.kind,
    createdAt: row.created_at,
    lastSeenAt: row.last_seen_at,
  }
}

export class DeviceRegistry {
  readonly #db: D1Database
  readonly #now: () => Date

  constructor(db: D1Database, now: () => Date = () => new Date()) {
    this.#db = db
    this.#now = now
  }

  /** A fresh pairing code; earlier unused ones that expired are swept. */
  async startPairing(): Promise<{ code: string; expiresAt: string }> {
    const code = randomSecret(24)
    const now = this.#now()
    const expiresAt = new Date(now.getTime() + PAIRING_MINUTES * 60_000).toISOString()
    await this.#db.batch([
      this.#db.prepare('DELETE FROM pairing_codes WHERE expires_at <= ?1').bind(now.toISOString()),
      this.#db
        .prepare('INSERT INTO pairing_codes(code_hash, expires_at) VALUES (?1, ?2)')
        .bind(await hashSecret(code), expiresAt),
    ])
    return { code, expiresAt }
  }

  /**
   * Trade a pairing code for a new device and its key. Null when the code is
   * unknown, already used or expired. The code is spent either way.
   */
  async claim(
    code: string,
    name: string,
    kind: DeviceKind,
  ): Promise<{ device: Device; key: string } | null> {
    const spent = await this.#db
      .prepare('DELETE FROM pairing_codes WHERE code_hash = ?1 RETURNING expires_at')
      .bind(await hashSecret(code))
      .first<{ expires_at: string }>()
    const now = this.#now().toISOString()
    if (spent === null || spent.expires_at <= now) {
      return null
    }
    return await this.register(name, kind)
  }

  /** Add a device directly (the owner's own Mac). */
  async register(name: string, kind: DeviceKind): Promise<{ device: Device; key: string }> {
    const key = randomSecret(32)
    const now = this.#now().toISOString()
    const row: DeviceRow = {
      id: crypto.randomUUID(),
      name: cleanDeviceName(name),
      kind,
      created_at: now,
      last_seen_at: now,
    }
    await this.#db
      .prepare(
        `INSERT INTO devices(id, name, kind, key_hash, created_at, last_seen_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)`,
      )
      .bind(row.id, row.name, row.kind, await hashSecret(key), row.created_at, row.last_seen_at)
      .run()
    return { device: toDevice(row), key }
  }

  /** The device holding `key`, marked as seen now; null for an unknown key. */
  async authenticate(key: string | null): Promise<Device | null> {
    if (key === null || key === '') {
      return null
    }
    const row = await this.#db
      .prepare('SELECT id, name, kind, created_at, last_seen_at FROM devices WHERE key_hash = ?1')
      .bind(await hashSecret(key))
      .first<DeviceRow>()
    if (row === null) {
      return null
    }
    await this.#touch(row)
    return toDevice(row)
  }

  /** Mark `id` as seen now (the owner's Mac reports itself by id). */
  async seen(id: string): Promise<void> {
    const row = await this.#db
      .prepare('SELECT id, name, kind, created_at, last_seen_at FROM devices WHERE id = ?1')
      .bind(id)
      .first<DeviceRow>()
    if (row !== null) {
      await this.#touch(row)
    }
  }

  async #touch(row: DeviceRow): Promise<void> {
    const now = this.#now()
    if (now.getTime() - Date.parse(row.last_seen_at) < SEEN_EVERY_MS) {
      return
    }
    row.last_seen_at = now.toISOString()
    await this.#db
      .prepare('UPDATE devices SET last_seen_at = ?1 WHERE id = ?2')
      .bind(row.last_seen_at, row.id)
      .run()
  }

  async list(): Promise<Device[]> {
    const { results } = await this.#db
      .prepare('SELECT id, name, kind, created_at, last_seen_at FROM devices ORDER BY created_at')
      .all<DeviceRow>()
    return results.map(toDevice)
  }

  /** Revoke a device; true when it existed. */
  async remove(id: string): Promise<boolean> {
    const result = await this.#db.prepare('DELETE FROM devices WHERE id = ?1').bind(id).run()
    return result.meta.changes > 0
  }
}

export function cleanDeviceName(name: string): string {
  const clean = name
    .replaceAll(/[\p{Cc}\p{Cf}]/gu, '')
    .trim()
    .slice(0, MAX_DEVICE_NAME)
  return clean === '' ? 'Device' : clean
}

export function isDeviceKind(value: unknown): value is DeviceKind {
  return typeof value === 'string' && (DEVICE_KINDS as readonly string[]).includes(value)
}

/**
 * `/devices`: `POST /devices/pair` (owner) shows a pairing code; `POST
 * /devices/claim` trades one for a device key; `POST /devices` (owner)
 * registers the owner's own Mac; `GET /devices` lists them with the
 * database's size, split and cap (`storage.ts`); `DELETE /devices/<id>` revokes one (the owner any, a device itself);
 * `POST /devices/push-token` (a device) hands over its APNs token and `DELETE`
 * takes it back (`push.ts`); `POST /devices/activity-token` hands over a Live
 * Activity token (`start` or `update`) and `DELETE` takes both back
 * (`agent-activity.ts`).
 */
export async function handleDevices(
  request: Request,
  db: D1Database,
  key: string | null,
  owner: boolean,
  /** True when R2 is bound, so the attachments' storage is reported too. */
  filesOn = false,
): Promise<Response> {
  const url = new URL(request.url)
  const devices = new DeviceRegistry(db)
  const unauthorized = () => Response.json({ error: 'unauthorized' }, { status: 401 })
  if (url.pathname === '/devices/claim' && request.method === 'POST') {
    const body = (await request.json().catch(() => null)) as {
      code?: unknown
      name?: unknown
      kind?: unknown
    } | null
    if (
      typeof body?.code !== 'string' ||
      typeof body.name !== 'string' ||
      !isDeviceKind(body.kind)
    ) {
      return Response.json({ error: 'expected { code, name, kind }' }, { status: 400 })
    }
    const claimed = await devices.claim(body.code, body.name, body.kind)
    if (claimed === null) {
      return Response.json({ error: 'this code expired or was already used' }, { status: 410 })
    }
    return Response.json(claimed)
  }
  if (url.pathname === '/devices/push-token') {
    const self = await devices.authenticate(key)
    if (self === null) {
      return unauthorized()
    }
    const registry = new PushRegistry(db)
    if (request.method === 'DELETE') {
      await registry.setTarget(self.id, null)
      return new Response(null, { status: 204 })
    }
    if (request.method !== 'POST') {
      return Response.json({ error: 'not found' }, { status: 404 })
    }
    const body = (await request.json().catch(() => null)) as Record<string, unknown> | null
    const token = cleanPushToken(body?.['token'])
    const topic = cleanPushTopic(body?.['topic'])
    const env = body?.['env']
    if (token === null || topic === null || !isPushEnv(env)) {
      return Response.json(
        {
          error:
            'expected {token: hex APNs token, env: "sandbox" | "production", topic: bundle id}',
        },
        { status: 400 },
      )
    }
    await registry.setTarget(self.id, { token, env, topic })
    return new Response(null, { status: 204 })
  }
  if (url.pathname === '/devices/activity-token') {
    const self = await devices.authenticate(key)
    if (self === null) {
      return unauthorized()
    }
    const activity = new AgentActivity(db)
    if (request.method === 'DELETE') {
      await activity.forget(self.id)
      return new Response(null, { status: 204 })
    }
    if (request.method !== 'POST') {
      return Response.json({ error: 'not found' }, { status: 404 })
    }
    const body = (await request.json().catch(() => null)) as Record<string, unknown> | null
    const kind = body?.['kind']
    const token = cleanActivityToken(body?.['token'])
    const topic = cleanPushTopic(body?.['topic'])
    const env = body?.['env']
    if (!isActivityTokenKind(kind) || token === null || topic === null || !isPushEnv(env)) {
      return Response.json(
        {
          error:
            'expected {kind: "start" | "update", token: hex ActivityKit token, env: "sandbox" | "production", topic: bundle id}',
        },
        { status: 400 },
      )
    }
    await activity.setToken(self.id, kind, { token, env, topic })
    return new Response(null, { status: 204 })
  }
  if (url.pathname === '/devices/pair' && request.method === 'POST') {
    return owner ? Response.json(await devices.startPairing()) : unauthorized()
  }
  if (url.pathname === '/devices' && request.method === 'POST') {
    if (!owner) {
      return unauthorized()
    }
    const body = (await request.json().catch(() => null)) as {
      name?: unknown
      kind?: unknown
    } | null
    if (typeof body?.name !== 'string' || !isDeviceKind(body.kind)) {
      return Response.json({ error: 'expected { name, kind }' }, { status: 400 })
    }
    return Response.json(await devices.register(body.name, body.kind))
  }
  if (url.pathname === '/devices' && request.method === 'GET') {
    if (!owner && (await devices.authenticate(key)) === null) {
      return unauthorized()
    }
    return Response.json({
      devices: await devices.list(),
      storage: await readStorage(db),
      files: filesOn ? await filesUsage(new FileStore(db)) : null,
    })
  }
  const id = url.pathname.slice('/devices/'.length)
  if (
    url.pathname.startsWith('/devices/') &&
    id !== '' &&
    !id.includes('/') &&
    request.method === 'DELETE'
  ) {
    const target = decodeURIComponent(id)
    // The owner revokes any device; a paired device may revoke only itself,
    // so disconnecting on the iPhone also takes it off every list (0.8.8).
    if (!owner) {
      const self = await devices.authenticate(key)
      if (self === null) {
        return unauthorized()
      }
      if (self.id !== target) {
        return Response.json({ error: 'forbidden' }, { status: 403 })
      }
    }
    return (await devices.remove(target))
      ? new Response(null, { status: 204 })
      : Response.json({ error: 'not found' }, { status: 404 })
  }
  return Response.json({ error: 'not found' }, { status: 404 })
}

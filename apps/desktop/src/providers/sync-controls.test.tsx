import { renderHook } from 'vitest-browser-react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { parsePairingLink, type KoreCloudAccess } from '@kore/core'
import { useSyncControls } from './sync-controls'

const WORKER = 'https://kore-cloud.me.workers.dev'
const CODE = 'cd'.repeat(24)

const mocks = vi.hoisted(() => ({
  access: null as KoreCloudAccess | null,
  fetch: vi.fn<(input: RequestInfo | URL, init?: RequestInit) => Promise<Response>>(),
}))

vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/Users/me/Vault', name: 'Vault', generation: 1 } }),
}))
vi.mock('@/providers/sync-provider', () => ({ useSyncContext: () => null }))
vi.mock('@/providers/cloud-sync-provider', () => ({
  useCloudSync: () => ({
    access: mocks.access,
    status: null,
    confirmDeletions: async () => {},
    restart: () => {},
  }),
}))
vi.mock('@/lib/provider-fetch', () => ({ providerFetch: mocks.fetch }))

const owner: KoreCloudAccess = {
  url: WORKER,
  key: 'owner-key',
  vaultRoot: '/Users/me/Vault',
  role: 'owner',
  deviceId: null,
}

beforeEach(() => {
  mocks.access = owner
  mocks.fetch.mockReset()
  mocks.fetch.mockImplementation(async (input) => {
    const path = new URL(String(input)).pathname
    if (path === '/devices/pair') {
      return Response.json({ code: CODE, expiresAt: '2026-11-30T10:10:00.000Z' })
    }
    return Response.json({
      devices: [
        {
          id: 'd1',
          name: 'iPhone',
          kind: 'iphone',
          createdAt: '2026-11-29T10:00:00.000Z',
          lastSeenAt: '2026-11-29T11:00:00.000Z',
        },
      ],
      storage: { usedBytes: 10, limitBytes: 100 },
    })
  })
})

describe('useSyncControls', () => {
  it('lists this Mac first, then the paired devices and storage', async () => {
    const { result } = await renderHook(() => useSyncControls())
    await expect.poll(() => result.current?.devices?.length).toBe(2)
    expect(result.current?.primary).toBe('kore-cloud')
    expect(result.current?.devices?.map((device) => device.name)).toEqual(['This Mac', 'iPhone'])
    expect(result.current?.storage).toEqual({ usedBytes: 10, limitBytes: 100 })
  })

  it('hands out a pairing link that never carries the owner key', async () => {
    const { result } = await renderHook(() => useSyncControls())
    const code = await result.current!.startPairing()
    expect(parsePairingLink(code.payload)).toEqual({ url: WORKER, code: CODE })
    expect(code.payload).not.toContain('owner-key')
    expect(code.expiresAt).toBe(Date.parse('2026-11-30T10:10:00.000Z'))
  })

  it('lets only the owner add a device', async () => {
    mocks.access = { ...owner, key: 'device-key', role: 'device', deviceId: 'd1' }
    const { result } = await renderHook(() => useSyncControls())
    await expect(result.current!.startPairing()).rejects.toThrow('Only the Mac')
    await expect.poll(() => result.current?.devices?.[0]?.isThisDevice).toBe(true)
  })

  it('lets the owner disconnect a device, then lists the devices again', async () => {
    const { result } = await renderHook(() => useSyncControls())
    await expect.poll(() => result.current?.devices?.length).toBe(2)
    const before = mocks.fetch.mock.calls.length
    await result.current!.removeDevice!('d1')
    const [input, init] = mocks.fetch.mock.calls[before] as [string, RequestInit]
    expect(new URL(input).pathname).toBe('/devices/d1')
    expect(init.method).toBe('DELETE')
    await expect.poll(() => mocks.fetch.mock.calls.length).toBe(before + 2)
  })

  it('gives a paired device no way to disconnect others', async () => {
    mocks.access = { ...owner, key: 'device-key', role: 'device', deviceId: 'd1' }
    const { result } = await renderHook(() => useSyncControls())
    await expect.poll(() => result.current?.devices?.length).toBe(1)
    expect(result.current?.removeDevice).toBeNull()
  })

  it('asks Kore Cloud again when refreshed, so a new iPhone shows up', async () => {
    const { result } = await renderHook(() => useSyncControls())
    await expect.poll(() => result.current?.devices?.length).toBe(2)
    const before = mocks.fetch.mock.calls.length
    result.current!.refreshDevices()
    await expect.poll(() => mocks.fetch.mock.calls.length).toBe(before + 1)
  })
})

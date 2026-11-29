import { describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { DeviceRegistry, PAIRING_MINUTES, cleanDeviceName } from './devices'
import { SCHEMA } from './schema'

async function registry(clock: { now: number }): Promise<DeviceRegistry> {
  const { binding } = fakeD1()
  await binding.batch(SCHEMA.map((statement) => binding.prepare(statement)))
  return new DeviceRegistry(binding, () => new Date(clock.now))
}

describe('DeviceRegistry', () => {
  it('pairs a phone once with a code, and its key then authenticates', async () => {
    const clock = { now: Date.UTC(2026, 10, 29, 18) }
    const devices = await registry(clock)
    const { code } = await devices.startPairing()
    const claimed = await devices.claim(code, "Mario's iPhone", 'iphone')
    expect(claimed?.device).toMatchObject({ name: "Mario's iPhone", kind: 'iphone' })
    expect(await devices.claim(code, 'Thief', 'iphone')).toBeNull()
    expect((await devices.authenticate(claimed?.key ?? null))?.id).toBe(claimed?.device.id)
    expect(await devices.authenticate('not-a-key')).toBeNull()
  })

  it('refuses an expired code', async () => {
    const clock = { now: Date.UTC(2026, 10, 29, 18) }
    const devices = await registry(clock)
    const { code } = await devices.startPairing()
    clock.now += PAIRING_MINUTES * 60_000 + 1
    expect(await devices.claim(code, 'iPhone', 'iphone')).toBeNull()
  })

  it('lists, marks seen at most every few minutes, and revokes', async () => {
    const clock = { now: Date.UTC(2026, 10, 29, 18) }
    const devices = await registry(clock)
    const mac = await devices.register('MacBook', 'mac')
    clock.now += 60_000
    await devices.seen(mac.device.id)
    expect((await devices.list())[0]?.lastSeenAt).toBe(mac.device.lastSeenAt)
    clock.now += 10 * 60_000
    await devices.seen(mac.device.id)
    expect((await devices.list())[0]?.lastSeenAt).toBe(new Date(clock.now).toISOString())
    expect(await devices.remove(mac.device.id)).toBe(true)
    expect(await devices.authenticate(mac.key)).toBeNull()
    expect(await devices.list()).toEqual([])
  })

  it('cleans device names', () => {
    expect(cleanDeviceName('  iPhone\u{0} ')).toBe('iPhone')
    expect(cleanDeviceName('')).toBe('Device')
    expect(cleanDeviceName('x'.repeat(100))).toHaveLength(60)
  })
})

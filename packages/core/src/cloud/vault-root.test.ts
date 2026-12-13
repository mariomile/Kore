import { afterEach, describe, expect, it } from 'vitest'
import { setBridge } from '../ipc/bridge'
import {
  KORE_CLOUD_DEVICE_SECRET,
  koreCloudCanSyncPhoneVault,
  loadKoreCloudAccessForVault,
  moveKoreCloudToVault,
  sameVaultRoot,
  vaultRootKey,
} from './app'

afterEach(() => setBridge(null))

const OLD =
  '/private/var/mobile/Containers/Data/Application/1B2C3D4E-0000-4000-8000-000000000001/Documents/marioverse.ai'
const NEW =
  '/var/mobile/Containers/Data/Application/9F8E7D6C-0000-4000-8000-000000000002/Documents/marioverse.ai'

/** A keychain holding only a paired device's secret; returns what was written. */
function keychain(device: Record<string, string> | null): Map<string, string> {
  const secrets = new Map<string, string>()
  if (device !== null) {
    secrets.set(KORE_CLOUD_DEVICE_SECRET, JSON.stringify(device))
  }
  setBridge({
    invoke: async (command: string, args: Record<string, unknown> = {}) => {
      const name = String(args.name)
      if (command === 'secret_get') {
        return secrets.get(name) ?? null
      }
      if (command === 'secret_set') {
        secrets.set(name, String(args.value))
        return null
      }
      throw new Error(`unexpected command ${command}`)
    },
    listen: async () => () => {},
  })
  return secrets
}

/** The paired device's secret as it now sits in the keychain. */
function storedDevice(secrets: Map<string, string>): { vaultRoot?: string; key?: string } {
  return JSON.parse(secrets.get(KORE_CLOUD_DEVICE_SECRET) ?? '{}') as {
    vaultRoot?: string
    key?: string
  }
}

const device = { url: 'https://kore-cloud.me.workers.dev', key: 'device-key', deviceId: 'd1' }

describe('sameVaultRoot', () => {
  it('sees an iPhone vault the sandbox moved on update as the same vault', () => {
    expect(sameVaultRoot(OLD, NEW)).toBe(true)
    expect(vaultRootKey(NEW)).toBe(
      '/var/mobile/Containers/Data/Application/*/Documents/marioverse.ai',
    )
  })

  it('still tells different vaults apart', () => {
    expect(sameVaultRoot(OLD, NEW.replace('marioverse.ai', 'other'))).toBe(false)
    expect(sameVaultRoot('/Users/me/Vaults/a', '/Users/me/Vaults/b')).toBe(false)
    expect(sameVaultRoot('/Users/me/Vaults/a', '/Users/me/Vaults/a')).toBe(true)
  })
})

describe('loadKoreCloudAccessForVault', () => {
  it('keeps a paired iPhone on Kore Cloud after an update moves its vault', async () => {
    const secrets = keychain({ ...device, vaultRoot: OLD })
    const access = await loadKoreCloudAccessForVault(NEW)
    expect(access).toMatchObject({ role: 'device', deviceId: 'd1', vaultRoot: NEW })
    expect(storedDevice(secrets)).toMatchObject({
      vaultRoot: NEW,
      key: 'device-key',
    })
  })

  it('gives nothing for another vault, and leaves the keychain alone', async () => {
    const secrets = keychain({ ...device, vaultRoot: OLD })
    expect(await loadKoreCloudAccessForVault('/Users/me/Vaults/other')).toBeNull()
    expect(storedDevice(secrets).vaultRoot).toBe(OLD)
  })
})

describe('koreCloudCanSyncPhoneVault', () => {
  it('refuses a vault in iCloud Drive and allows one on the iPhone', () => {
    expect(
      koreCloudCanSyncPhoneVault(
        '/private/var/mobile/Library/Mobile Documents/iCloud~app~kore/Documents/marioverse.ai',
      ),
    ).toBe(false)
    expect(koreCloudCanSyncPhoneVault(NEW)).toBe(true)
  })
})

describe('moveKoreCloudToVault', () => {
  it('points the paired device at the new vault and keeps its key', async () => {
    const secrets = keychain({
      ...device,
      vaultRoot: '/private/var/mobile/Library/Mobile Documents/iCloud~app~kore/Documents/v',
    })
    await moveKoreCloudToVault(NEW)
    expect(storedDevice(secrets)).toMatchObject({ vaultRoot: NEW, key: 'device-key' })
    expect(await loadKoreCloudAccessForVault(NEW)).toMatchObject({ vaultRoot: NEW })
  })

  it('does nothing without Kore Cloud', async () => {
    const secrets = keychain(null)
    await moveKoreCloudToVault(NEW)
    expect(secrets.size).toBe(0)
  })
})

import { afterEach, describe, expect, it } from 'vitest'
import { DEFAULT_VAULT_LAYOUT, setVaultLayout, type VaultLayout } from '../graph/vault-layout'
import { publishVaultLayout } from './layout-publisher'

const OWN: VaultLayout = { ...DEFAULT_VAULT_LAYOUT, obsidian: true, newNoteFolder: 'Inbox' }

/** A fake Kore Cloud whose publishes finish only when the test says so. */
function fakeCloud() {
  const calls: { layout: VaultLayout; signal?: AbortSignal; done: () => void }[] = []
  return {
    calls,
    publishLayout: (layout: VaultLayout, signal?: AbortSignal) =>
      new Promise<void>((resolve) => {
        calls.push({ layout, ...(signal === undefined ? {} : { signal }), done: resolve })
      }),
  }
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0))

afterEach(() => setVaultLayout(DEFAULT_VAULT_LAYOUT))

describe('publishVaultLayout', () => {
  it('publishes nothing for a vault with no settings of its own', async () => {
    const cloud = fakeCloud()
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, dailySource: 'files' })
    const stop = publishVaultLayout(cloud)
    setVaultLayout(DEFAULT_VAULT_LAYOUT)
    await settle()
    expect(cloud.calls).toEqual([])
    stop()
  })

  it('sends one layout at a time and ends on the newest, a reset included', async () => {
    const cloud = fakeCloud()
    setVaultLayout(OWN)
    const stop = publishVaultLayout(cloud)
    setVaultLayout({ ...OWN, newNoteFolder: 'Later' })
    setVaultLayout(DEFAULT_VAULT_LAYOUT)
    expect(cloud.calls).toHaveLength(1)
    cloud.calls[0]?.done()
    await settle()
    expect(cloud.calls.map((call) => call.layout.newNoteFolder)).toEqual(['Inbox', 'notes'])
    cloud.calls[1]?.done()
    await settle()
    expect(cloud.calls).toHaveLength(2)
    stop()
  })

  it('aborts the publish in flight and hears nothing more once stopped', async () => {
    const cloud = fakeCloud()
    setVaultLayout(OWN)
    const stop = publishVaultLayout(cloud)
    stop()
    setVaultLayout({ ...OWN, newNoteFolder: 'Later' })
    await settle()
    expect(cloud.calls).toHaveLength(1)
    expect(cloud.calls[0]?.signal?.aborted).toBe(true)
  })
})

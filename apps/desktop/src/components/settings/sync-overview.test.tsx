import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { describe, expect, it, vi } from 'vitest'
import { PHONE_VAULT_IN_ICLOUD, type SyncDevice } from '@kore/core'
import { AddDeviceDialog, SyncDeviceList, SyncMethodTiles, SyncStatusHero } from './sync-overview'
import { SyncStorageMeter } from './sync-storage-meter'

const now = Date.now()

describe('SyncStatusHero', () => {
  it('says the vault is in sync and when it last changed', async () => {
    await render(
      <SyncStatusHero
        primary="kore-cloud"
        status={{ state: 'in-sync', lastChangeAt: now - 5 * 60_000 }}
        onConfirmDeletions={() => {}}
      />,
    )
    await expect.element(page.getByText('Everything is in sync')).toBeVisible()
    await expect
      .element(page.getByText('With Kore Cloud · last change 5 minutes ago'))
      .toBeVisible()
  })

  it('asks before a paused mass deletion goes through', async () => {
    const confirm = vi.fn()
    await render(
      <SyncStatusHero
        primary="github"
        status={{
          state: 'paused',
          lastChangeAt: null,
          pausedDeletion: {
            direction: 'incoming',
            deleted: 812,
            tracked: 900,
            paths: ['daily/2023-11-22.md', 'Input/Books/Sapiens.md'],
          },
        }}
        onConfirmDeletions={confirm}
      />,
    )
    await expect.element(page.getByText('Sync is paused')).toBeVisible()
    await expect.element(page.getByText(/deleting 812 of 900 notes/)).toBeVisible()
    await expect.element(page.getByText('Sapiens')).toBeVisible()
    await expect.element(page.getByText('Input/Books')).toBeVisible()
    await page.getByRole('button', { name: 'Delete them anyway' }).click()
    expect(confirm).toHaveBeenCalledOnce()
  })

  it('offers to move an iCloud Drive vault onto the iPhone', async () => {
    const move = vi.fn()
    await render(
      <SyncStatusHero
        primary="kore-cloud"
        status={PHONE_VAULT_IN_ICLOUD}
        onConfirmDeletions={() => {}}
        onMoveToPhoneVault={move}
      />,
    )
    await expect.element(page.getByText('Sync is paused')).toBeVisible()
    await expect.element(page.getByText(/not in iCloud Drive/)).toBeVisible()
    await page.getByRole('button', { name: 'Move notes to this iPhone' }).click()
    expect(move).toHaveBeenCalledOnce()
  })

  it('claims nothing while the state is still unknown', async () => {
    await render(<SyncStatusHero primary="github" status={null} onConfirmDeletions={() => {}} />)
    await expect.element(page.getByText('Sync is on')).toBeVisible()
    await expect.element(page.getByText('With GitHub')).toBeVisible()
  })

  it('reads as off when nothing syncs', async () => {
    await render(<SyncStatusHero primary="off" status={null} onConfirmDeletions={() => {}} />)
    await expect.element(page.getByText('Sync is off')).toBeVisible()
  })
})

describe('SyncMethodTiles', () => {
  it('marks the active method and hands back another', async () => {
    const pick = vi.fn()
    await render(<SyncMethodTiles primary="github" onPick={pick} />)
    await expect
      .element(page.getByRole('button', { name: /GitHub/ }))
      .toHaveAttribute('aria-pressed', 'true')
    await page.getByRole('button', { name: /Kore Cloud/ }).click()
    expect(pick).toHaveBeenCalledWith('kore-cloud')
  })
})

describe('SyncDeviceList', () => {
  const devices: SyncDevice[] = [
    { id: null, name: 'MacBook Pro', kind: 'mac', lastSeenAt: now, isThisDevice: true },
    {
      id: 'd1',
      name: 'iPhone',
      kind: 'iphone',
      lastSeenAt: now - 2 * 3_600_000,
      isThisDevice: false,
    },
  ]

  it('offers no Add row without a way to add', async () => {
    await render(<SyncDeviceList devices={devices} />)
    await expect.element(page.getByText('MacBook Pro')).toBeVisible()
    expect(page.getByRole('button', { name: 'Add iPhone' }).elements()).toHaveLength(0)
  })

  it('lists each device with when it was last seen, and adds an iPhone', async () => {
    const add = vi.fn()
    await render(<SyncDeviceList devices={devices} onAdd={add} />)
    await expect.element(page.getByText('This device')).toBeVisible()
    await expect.element(page.getByText('Seen 2 hours ago')).toBeVisible()
    await page.getByRole('button', { name: 'Add iPhone' }).click()
    expect(add).toHaveBeenCalledOnce()
  })

  it('disconnects another device from its menu, never this one', async () => {
    const remove = vi.fn()
    await render(<SyncDeviceList devices={devices} onRemove={remove} />)
    expect(page.getByRole('button', { name: 'MacBook Pro options' }).elements()).toHaveLength(0)
    await page.getByRole('button', { name: 'iPhone options' }).click()
    await page.getByRole('menuitem', { name: 'Disconnect' }).click()
    expect(remove).toHaveBeenCalledWith(expect.objectContaining({ id: 'd1', name: 'iPhone' }))
  })
})

describe('SyncStorageMeter', () => {
  const limitBytes = 500 * 1024 * 1024

  it('shows the space used against the 500 MB cap', async () => {
    await render(<SyncStorageMeter storage={{ usedBytes: 42 * 1024 * 1024, limitBytes }} />)
    await expect.element(page.getByText('42 MB of 500 MB')).toBeVisible()
    await expect
      .element(page.getByRole('meter', { name: 'Space used' }))
      .toHaveAttribute('aria-valuenow', String(42 * 1024 * 1024))
    await expect.element(page.getByText(/nothing is lost or charged/)).toBeVisible()
  })

  it('splits the space into notes, history and trash', async () => {
    const mb = 1024 * 1024
    await render(
      <SyncStorageMeter
        storage={{
          usedBytes: 142 * mb,
          limitBytes,
          plan: 'free',
          parts: { notes: 96 * mb, history: 46 * mb, trash: 0 },
        }}
      />,
    )
    await expect.element(page.getByText('96 MB')).toBeVisible()
    await expect.element(page.getByText('46 MB')).toBeVisible()
    await expect.element(page.getByText('empty')).toBeVisible()
    await expect.element(page.getByText(/grows to 10 GB by itself/)).toBeVisible()
  })

  it('follows a Workers Paid cap in gigabytes', async () => {
    const gb = 1024 * 1024 * 1024
    await render(
      <SyncStorageMeter storage={{ usedBytes: 1.4 * gb, limitBytes: 10 * gb, plan: 'paid' }} />,
    )
    await expect.element(page.getByText('1.4 GB of 10 GB')).toBeVisible()
    await expect.element(page.getByText(/^Workers Paid on your Cloudflare/)).toBeVisible()
  })

  it('shows PDFs and images on their own bar once R2 is on', async () => {
    const gb = 1024 * 1024 * 1024
    await render(
      <SyncStorageMeter
        storage={{ usedBytes: 42 * 1024 * 1024, limitBytes }}
        files={{ usedBytes: 1.2 * gb, limitBytes: 10 * gb }}
      />,
    )
    await expect.element(page.getByText('1.2 GB of 10 GB')).toBeVisible()
    await expect
      .element(page.getByRole('meter', { name: 'PDFs and images' }))
      .toHaveAttribute('aria-valuenow', String(1.2 * gb))
    await expect.element(page.getByText(/R2 file storage is on/)).not.toBeInTheDocument()
  })

  it('says PDFs and images wait for R2 while it is off', async () => {
    await render(<SyncStorageMeter storage={{ usedBytes: 42 * 1024 * 1024, limitBytes }} />)
    await expect.element(page.getByText(/sync once R2 file storage is on/)).toBeVisible()
    await expect
      .element(page.getByRole('meter', { name: 'PDFs and images' }))
      .not.toBeInTheDocument()
  })

  it('says when the database is nearly full', async () => {
    await render(<SyncStorageMeter storage={{ usedBytes: 0.85 * limitBytes, limitBytes }} />)
    await expect.element(page.getByText(/^Almost full/)).toBeVisible()
  })
})

describe('AddDeviceDialog', () => {
  it('draws a fresh pairing code as a QR code', async () => {
    const startPairing = vi.fn(async () => ({
      payload: 'kore://pair?url=https%3A%2F%2Fexample.workers.dev&code=ABC123',
      expiresAt: now + 10 * 60_000,
    }))
    await render(
      <AddDeviceDialog open onOpenChange={() => {}} startPairing={startPairing} joined={null} />,
    )
    await expect.element(page.getByRole('img', { name: 'QR code to add an iPhone' })).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'Copy link' })).toBeVisible()
    expect(startPairing).toHaveBeenCalledOnce()
  })

  it('explains why a code could not be made', async () => {
    const startPairing = vi.fn(async () => {
      throw new Error('Only the Mac that set up Kore Cloud can add a device.')
    })
    await render(
      <AddDeviceDialog open onOpenChange={() => {}} startPairing={startPairing} joined={null} />,
    )
    await expect
      .element(page.getByText('Only the Mac that set up Kore Cloud can add a device.'))
      .toBeVisible()
  })

  it('says the iPhone joined once it shows up, and closes with Done', async () => {
    const onOpenChange = vi.fn()
    await render(
      <AddDeviceDialog
        open
        onOpenChange={onOpenChange}
        startPairing={async () => ({ payload: 'kore://pair', expiresAt: now })}
        joined={{ id: 'd2', name: 'iPhone', kind: 'iphone', lastSeenAt: now, isThisDevice: false }}
      />,
    )
    await expect.element(page.getByText('iPhone is connected')).toBeVisible()
    await page.getByRole('button', { name: 'Done' }).click()
    expect(onOpenChange).toHaveBeenCalledWith(false)
  })
})

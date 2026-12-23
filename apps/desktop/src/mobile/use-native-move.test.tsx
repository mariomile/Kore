import type { ReactElement } from 'react'
import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { setBridge } from '@kore/core'
import { NativeMoveScreen } from './native-move-screen'
import { useNativeMove } from './use-native-move'

vi.mock('@tauri-apps/plugin-opener', () => ({ openUrl: vi.fn(async () => {}) }))
vi.mock('@/lib/provider-fetch', () => ({
  providerFetch: (input: string) => koreCloud(input),
}))

const ROOT = '/var/mobile/Documents'
const GRAPH = { root: ROOT, name: 'Documents', generation: 3 }

let staged: { path: string; modifiedMs: number; size: number }[]
let folder: 'none' | 'waiting' | 'imported'
let written: unknown[]
let cloudKey: string | null
let recording: boolean
let shared: number
let writing: Promise<void>
let koreCloud: (url: string) => Promise<Response>
/** Attachments on this iPhone; reading one fails, as on a damaged disk. */
let attachments: { path: string; modifiedMs: number; size: number }[]

beforeEach(() => {
  staged = []
  folder = 'none'
  written = []
  cloudKey = null
  recording = false
  shared = 0
  writing = Promise.resolve()
  attachments = []
  koreCloud = async () => {
    throw new TypeError('no network')
  }
  setBridge({
    invoke: async (command, args = {}) => {
      switch (command) {
        case 'native_handoff_status':
          return { available: true, imported: folder === 'imported' }
        case 'native_handoff_write':
          written.push(args.vaults)
          await writing
          folder = 'waiting'
          return {
            version: 1,
            createdMs: 1,
            vaults: [
              {
                name: 'Documents',
                folder: 'vaults/0',
                conversations: 12,
                messages: 40,
                chatAttachments: 0,
                files: 7,
                left: 0,
                symlinks: 0,
              },
            ],
          }
        case 'native_handoff_withdraw':
          folder = folder === 'waiting' ? 'none' : folder
          return null
        case 'plugin:recording|list_staged':
          return { files: staged }
        case 'plugin:recording|recording_status':
          return { recording, elapsedMs: 0 }
        case 'capture_shared_inbox_relay': {
          // Shared while the first copy was being written.
          const relayed = written.length > 0 ? shared : 0
          shared -= relayed
          return relayed
        }
        case 'capture_inbox_list':
          return []
        case 'secret_get':
          return args.name === 'kore-cloud-device' ? cloudKey : null
        case 'list_files':
          return []
        case 'list_attachments':
          return attachments
        case 'asset_read':
          throw { kind: 'io', message: 'Input/output error' }
        case 'mobile_storage':
          return { localRoot: ROOT, icloudDocumentsRoot: null, icloudGraphRoots: [] }
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    listen: async () => () => {},
  })
})

afterEach(() => setBridge(null))

function Harness(): ReactElement {
  const move = useNativeMove(GRAPH)
  if (move.deciding) {
    return <p>Deciding</p>
  }
  if (move.screen === null) {
    return <p>My notes</p>
  }
  return (
    <NativeMoveScreen
      state={move.screen}
      onOpenNative={move.openNative}
      onRetry={move.retry}
      onStay={move.stay}
    />
  )
}

it('packs a vault that is only on this iPhone, then stops once the new app has it', async () => {
  await render(<Harness />)
  await expect.element(page.getByText('Ready for the new Kore')).toBeInTheDocument()
  expect(written).toEqual([[{ root: ROOT, name: 'Kore', leave: [] }]])
  await expect.element(page.getByText('Notes and files')).toBeInTheDocument()

  folder = 'imported'
  document.dispatchEvent(new Event('visibilitychange'))
  await expect.element(page.getByText('You’re on the new Kore')).toBeInTheDocument()
  expect(page.getByRole('button', { name: 'Stay here for now' }).query()).toBeNull()
})

it('takes the copy back before the notes can be edited again', async () => {
  await render(<Harness />)
  await expect.element(page.getByText('Ready for the new Kore')).toBeInTheDocument()
  await page.getByRole('button', { name: 'Stay here for now' }).click()
  await expect.element(page.getByText('My notes')).toBeInTheDocument()
  expect(folder).toBe('none')
})

it('waits for a copy being written before taking it back', async () => {
  let finish = (): void => {}
  writing = new Promise((resolve) => {
    finish = resolve
  })
  await render(<Harness />)
  await vi.waitFor(() => expect(written).toHaveLength(1))
  await page.getByRole('button', { name: 'Stay here for now' }).click()
  expect(page.getByText('My notes').query()).toBeNull()
  finish()
  await expect.element(page.getByText('My notes')).toBeInTheDocument()
  expect(folder).toBe('none')
})

it('packs again when something was shared meanwhile', async () => {
  shared = 1
  await render(<Harness />)
  await expect.element(page.getByText('Ready for the new Kore')).toBeInTheDocument()
  expect(written).toHaveLength(2)
})

it('says what is not saved yet instead of leaving it behind', async () => {
  staged = [{ path: '/tmp/memo.m4a', modifiedMs: 1, size: 10 }]
  await render(<Harness />)
  await expect.element(page.getByText(/voice recording is still being saved/)).toBeInTheDocument()
  expect(written).toEqual([])

  staged = []
  recording = true
  await page.getByRole('button', { name: 'Try again' }).click()
  await expect.element(page.getByText(/voice recording is still running/)).toBeInTheDocument()

  recording = false
  await page.getByRole('button', { name: 'Try again' }).click()
  await expect.element(page.getByText('Ready for the new Kore')).toBeInTheDocument()
})

const DEVICE_KEY = JSON.stringify({
  url: 'https://kore-cloud.me.workers.dev',
  key: 'device-key',
  deviceId: 'd1',
  vaultRoot: ROOT,
})

it('takes along an attachment Kore Cloud could not get, once the notes are there', async () => {
  cloudKey = DEVICE_KEY
  koreCloud = async () => Response.json({ changes: [], cursor: 0, more: false })
  attachments = [{ path: 'assets/scan.pdf', modifiedMs: 1, size: 10 }]
  await render(<Harness />)
  await expect.element(page.getByText('Ready for the new Kore')).toBeInTheDocument()
  expect(written).toEqual([[{ root: ROOT, name: 'Kore', leave: [] }]])
})

it('waits for Kore Cloud while notes may still be missing there', async () => {
  cloudKey = DEVICE_KEY
  await render(<Harness />)
  await expect.element(page.getByText(/aren’t in Kore Cloud yet/)).toBeInTheDocument()
  expect(written).toEqual([])
})

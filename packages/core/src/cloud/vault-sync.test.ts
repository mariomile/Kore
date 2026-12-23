import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { setBridge } from '../ipc/bridge'
import type { CloudFileChange } from './client'
import { fileHash } from './file-rules'
import { memoryCloudFileState } from './file-sync-engine'
import { memoryCloudSyncState } from './sync-state'
import { startVaultCloudSync } from './vault-sync'

/** The engines over the real disk side: a phone's folder behind the native commands. */

const bytes = (text: string) => new TextEncoder().encode(text)
const text = (data: Uint8Array | undefined) => data && new TextDecoder().decode(data)

/** iOS and macOS find one file under both spellings of an accented name. */
const onDisk = (path: string) => path.normalize('NFC')

function phone(files: Record<string, string>) {
  const disk = new Map(
    Object.entries(files).map(([path, data], index) => [
      onDisk(path),
      { path, data: bytes(data), modifiedMs: index + 1 },
    ]),
  )
  const trash: string[] = []
  let clock = 100
  let upload = new Uint8Array()
  setBridge({
    invoke: async (command, args) => {
      const path = String(args.path)
      switch (command) {
        case 'list_files':
          return []
        case 'list_attachments':
          return [...disk.values()].map(({ path: name, data, modifiedMs }) => ({
            path: name,
            modifiedMs,
            size: data.length,
          }))
        case 'asset_read_binary':
          return disk.get(onDisk(path))?.data.slice().buffer
        case 'note_delete':
          trash.push(`${path}:${text(disk.get(onDisk(path))?.data)}`)
          disk.delete(onDisk(path))
          return null
        case 'asset_upload_begin':
          upload = new Uint8Array()
          return 'upload'
        case 'asset_upload_abort':
          return null
        case 'asset_upload_commit_path':
          // As in Rust: a streamed file never lands on one already there.
          if (disk.has(onDisk(path))) {
            throw { kind: 'io', message: `target already exists: ${path}` }
          }
          disk.set(onDisk(path), { path, data: upload, modifiedMs: (clock += 1) })
          return null
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    invokeBinary: async (_command, body) => {
      upload = body.slice()
      return null
    },
    listen: async () => () => {},
  })
  return { read: (path: string) => text(disk.get(onDisk(path))?.data), trash }
}

/** A Worker holding `files`, each at version 2; null is a deletion. */
async function koreCloud(files: Record<string, string | null>) {
  const blobs = new Map<string, Uint8Array<ArrayBuffer>>()
  const changes: CloudFileChange[] = []
  for (const [path, data] of Object.entries(files)) {
    const hash = data === null ? null : await fileHash(bytes(data))
    if (hash !== null && data !== null) {
      blobs.set(hash, bytes(data))
    }
    const seq = changes.length + 1
    changes.push({ path, hash, size: data?.length ?? 0, version: 2, seq, author: null })
  }
  const pushed: string[] = []
  const fetcher = async (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
    const { pathname } = new URL(String(input))
    if (pathname === '/sync/changes') {
      return Response.json({ changes: [], cursor: 0, more: false })
    }
    if (pathname === '/sync/files/changes') {
      return Response.json({ changes, cursor: changes.length, more: false })
    }
    if (pathname === '/sync/files/push') {
      const { writes } = JSON.parse(String(init?.body)) as { writes: { path: string }[] }
      pushed.push(...writes.map((write) => write.path))
      return Response.json({
        results: writes.map(({ path }) => ({ path, status: 'ok', version: 3, seq: 99 })),
      })
    }
    const blob = blobs.get(pathname.split('/').at(-1) ?? '')
    return blob === undefined ? new Response(null, { status: 404 }) : new Response(blob)
  }
  return { fetcher, pushed }
}

/** One launch's first round, with what earlier launches agreed on. */
async function firstRound(
  fetcher: typeof fetch,
  agreed: Record<string, { text: string; modifiedMs: number }>,
) {
  const fileState = memoryCloudFileState()
  for (const [path, { text: data, modifiedMs }] of Object.entries(agreed)) {
    const hash = await fileHash(bytes(data))
    await fileState.set(path, { version: 1, hash, size: data.length, modifiedMs })
  }
  const sync = await startVaultCloudSync({
    access: {
      url: 'https://kore.test',
      key: 'key',
      role: 'device',
      deviceId: 'd1',
      vaultRoot: '/vault',
    },
    generation: 1,
    fetch: fetcher,
    state: memoryCloudSyncState(),
    fileState,
    isActive: () => false,
    onStatus: () => {},
    journalAgentWrites: false,
    publishLayout: false,
  })
  try {
    return await sync.settled()
  } finally {
    sync.stop()
  }
}

beforeEach(() => {
  vi.stubGlobal(
    'WebSocket',
    class {
      addEventListener(): void {}
      close(): void {}
    },
  )
})
afterEach(() => {
  setBridge(null)
  vi.unstubAllGlobals()
})

it('takes a file that changed elsewhere while the app was closed', async () => {
  const disk = phone({ 'assets/plan.pdf': 'v1' })
  const { fetcher } = await koreCloud({ 'assets/plan.pdf': 'v2' })
  const { attachments } = await firstRound(fetcher, {
    'assets/plan.pdf': { text: 'v1', modifiedMs: 1 },
  })
  expect(attachments).toMatchObject({ state: 'idle' })
  expect(disk.read('assets/plan.pdf')).toBe('v2')
  expect(disk.trash).toEqual(['assets/plan.pdf:v1'])
})

it('removes a file deleted elsewhere while the app was closed, instead of sending it back', async () => {
  const disk = phone({ 'assets/old.pdf': 'v1' })
  const { fetcher, pushed } = await koreCloud({ 'assets/old.pdf': null })
  await firstRound(fetcher, { 'assets/old.pdf': { text: 'v1', modifiedMs: 1 } })
  expect(disk.read('assets/old.pdf')).toBeUndefined()
  expect(pushed).toEqual([])
})

it('syncs again after its memory was lost', async () => {
  const disk = phone({ 'assets/plan.pdf': 'same' })
  const { fetcher } = await koreCloud({ 'assets/plan.pdf': 'same' })
  const { attachments } = await firstRound(fetcher, {})
  expect(attachments).toMatchObject({ state: 'idle' })
  expect(disk.trash).toEqual([])
})

it('leaves alone a file Kore Cloud also keeps under the other spelling of its accents', async () => {
  const composed = 'assets/caffè.pdf'.normalize('NFC')
  const decomposed = composed.normalize('NFD')
  const disk = phone({ [composed]: 'mine' })
  const { fetcher, pushed } = await koreCloud({ [composed]: 'newer', [decomposed]: 'other' })
  const { attachments } = await firstRound(fetcher, {
    [composed]: { text: 'mine', modifiedMs: 1 },
    [decomposed]: { text: 'older', modifiedMs: 1 },
  })
  expect(attachments).toMatchObject({ state: 'idle' })
  expect(disk.read(composed)).toBe('newer')
  expect(disk.trash).toEqual([`${composed}:mine`])
  expect(pushed).toEqual([])
})

it('follows a rename that only respells the accents', async () => {
  const composed = 'assets/caffè.pdf'.normalize('NFC')
  const decomposed = composed.normalize('NFD')
  const disk = phone({ [decomposed]: 'v1' })
  const { fetcher, pushed } = await koreCloud({ [composed]: 'v2', [decomposed]: null })
  await firstRound(fetcher, { [decomposed]: { text: 'v1', modifiedMs: 1 } })
  expect(disk.read(composed)).toBe('v2')
  expect(disk.trash).toEqual([`${decomposed}:v1`])
  expect(pushed).toEqual([])
})

it('says in words why a file could not be saved', async () => {
  phone({})
  const { fetcher } = await koreCloud({ 'assets/plan.pdf': 'v1' })
  const bridge = {
    invoke: async (command: string) => {
      if (command.startsWith('list_')) {
        return []
      }
      throw { kind: 'io', message: 'No space left on device' }
    },
    invokeBinary: async () => null,
    listen: async () => () => {},
  }
  setBridge(bridge)
  const { attachments } = await firstRound(fetcher, {})
  expect(attachments).toEqual({ state: 'offline', message: 'No space left on device' })
})

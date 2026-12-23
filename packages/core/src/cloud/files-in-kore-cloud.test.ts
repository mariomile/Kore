import { afterEach, expect, it } from 'vitest'
import { setBridge } from '../ipc/bridge'
import type { SyncedFile } from './file-sync-engine'
import { filesInKoreCloud } from './files-in-kore-cloud'
import { memoryCloudPathState, memoryCloudSyncState } from './sync-state'

afterEach(() => setBridge(null))

interface DiskFile {
  modifiedMs: number
  source?: string
  size?: number
}

function vault(notes: Record<string, DiskFile>, attachments: Record<string, DiskFile>): void {
  const listing = (files: Record<string, DiskFile>) =>
    Object.entries(files).map(([path, { modifiedMs, size = 1 }]) => ({
      path,
      modifiedMs,
      size,
    }))
  setBridge({
    invoke: async (command: string, args: Record<string, unknown> = {}) => {
      switch (command) {
        case 'list_files':
          return listing(notes)
        case 'list_attachments':
          return listing(attachments)
        case 'note_read':
          return notes[String(args.path)]?.source ?? ''
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    listen: async () => () => {},
  })
}

it('lists only what sync agreed on and nobody touched since', async () => {
  vault(
    {
      'notes/synced.md': { modifiedMs: 1, source: 'same' },
      // Downloaded a moment ago: its record has no time yet.
      'notes/just-pulled.md': { modifiedMs: 9, source: 'same' },
      'notes/diary.md': { modifiedMs: 2, source: '---\nprivate: true\n---\n' },
      'notes/grew-too-large.md': { modifiedMs: 5, source: 'now huge' },
    },
    {
      'assets/photo.png': { modifiedMs: 1, size: 10 },
      'assets/new.png': { modifiedMs: 1, size: 10 },
      'assets/redrawn.png': { modifiedMs: 7, size: 10 },
    },
  )
  const notes = memoryCloudSyncState()
  await notes.set('notes/synced.md', {
    version: 1,
    source: 'same',
    modifiedMs: 1,
  })
  await notes.set('notes/just-pulled.md', {
    version: 1,
    source: 'same',
    modifiedMs: 0,
  })
  await notes.set('notes/grew-too-large.md', {
    version: 1,
    source: 'small',
    modifiedMs: 1,
  })
  const files = memoryCloudPathState<SyncedFile>()
  const agreed = { version: 1, hash: 'a', size: 10, modifiedMs: 1 }
  await files.set('assets/photo.png', agreed)
  await files.set('assets/redrawn.png', agreed)

  expect(await filesInKoreCloud(1, { notes, files })).toEqual([
    'notes/synced.md',
    'notes/just-pulled.md',
    'assets/photo.png',
  ])
})

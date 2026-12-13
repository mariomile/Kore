import { afterEach, describe, expect, it } from 'vitest'
import { setBridge } from '../ipc/bridge'
import type { ActivitySitting } from './activity'
import { undoSitting, undoSittings, type UndoPreview } from './undo'

afterEach(() => {
  setBridge(null)
})

const COMMITTED = { committed: true, sha: 'abc', ahead: 1, skippedLargeFiles: [] }

const SITTING: ActivitySitting = {
  id: 'c2',
  author: { kind: 'agent', name: 'Grok' },
  startMs: 1,
  endMs: 2,
  commits: ['c2', 'c1'],
  notes: [],
}

function fakeBridge(preview: UndoPreview) {
  const calls: { command: string; args: Record<string, unknown> }[] = []
  setBridge({
    invoke: async (command, args) => {
      calls.push({ command, args })
      switch (command) {
        case 'git_undo_preview':
          return preview
        case 'git_commit_all':
          return COMMITTED
        case 'note_write':
          return 1
        case 'note_read':
          return 'current\n'
        default:
          return null
      }
    },
    listen: async () => () => {},
  })
  return calls
}

describe('undoSitting', () => {
  it('snapshots, writes back each note, removes created ones, then commits', async () => {
    const calls = fakeBridge({
      files: [
        { path: 'notes/a.md', content: 'before\n' },
        { path: 'notes/new.md', content: null },
        { path: 'daily/2026-11-08.md', content: null },
      ],
      conflicts: [],
    })
    const removed: string[] = []

    const result = await undoSitting(SITTING, 4, {
      remove: async (path) => {
        removed.push(path)
      },
    })

    expect(result).toEqual({
      kind: 'undone',
      notes: ['notes/a.md', 'notes/new.md', 'daily/2026-11-08.md'],
    })
    expect(calls.map((call) => call.command)).toEqual([
      'git_commit_all',
      'git_undo_preview',
      'note_read',
      'note_read',
      'note_read',
      'note_write',
      'note_write',
      'git_commit_all',
    ])
    expect(calls[1]!.args).toMatchObject({ newest: 'c2', oldest: 'c1', generation: 4 })
    expect(calls[6]!.args).toMatchObject({ path: 'daily/2026-11-08.md', contents: '' })
    expect(removed).toEqual(['notes/new.md'])
  })

  it('writes nothing when any note conflicts', async () => {
    const calls = fakeBridge({
      files: [
        { path: 'notes/a.md', content: 'before\n' },
        { path: 'assets/pic.png', content: null },
      ],
      conflicts: [{ path: 'notes/b.md', reason: 'changedSince' }],
    })

    const result = await undoSitting(SITTING, 4)

    expect(result).toEqual({
      kind: 'conflict',
      conflicts: [
        { path: 'notes/b.md', reason: 'changedSince' },
        { path: 'assets/pic.png', reason: 'notANote' },
      ],
    })
    expect(calls.map((call) => call.command)).toEqual(['git_commit_all', 'git_undo_preview'])
  })

  it('puts written notes back when a later write fails', async () => {
    const calls: { command: string; args: Record<string, unknown> }[] = []
    setBridge({
      invoke: async (command, args) => {
        calls.push({ command, args })
        switch (command) {
          case 'git_undo_preview':
            return {
              files: [
                { path: 'notes/a.md', content: 'before\n' },
                { path: 'notes/b.md', content: 'before\n' },
              ],
              conflicts: [],
            }
          case 'git_commit_all':
            return COMMITTED
          case 'note_read':
            return `now ${String(args.path)}\n`
          case 'note_write':
            if (args.path === 'notes/b.md') {
              throw new Error('disk full')
            }
            return 1
          default:
            return null
        }
      },
      listen: async () => () => {},
    })

    await expect(undoSitting(SITTING, 4)).rejects.toThrow('disk full')
    const writes = calls.filter((call) => call.command === 'note_write').map((call) => call.args)
    expect(writes.at(-1)).toMatchObject({ path: 'notes/a.md', contents: 'now notes/a.md\n' })
    expect(calls.at(-1)!.command).toBe('note_write')
  })
})

describe('undoSittings', () => {
  const older: ActivitySitting = {
    ...SITTING,
    id: 'b2',
    startMs: 0,
    endMs: 1,
    commits: ['b2', 'b1'],
  }

  it('undoes an agent’s runs newest first and names every note put back', async () => {
    const calls = fakeBridge({
      files: [{ path: 'notes/a.md', content: 'before\n' }],
      conflicts: [],
    })

    const result = await undoSittings([older, SITTING], 4)

    expect(result).toEqual({ kind: 'undone', notes: ['notes/a.md'] })
    const previews = calls.filter((call) => call.command === 'git_undo_preview')
    expect(previews.map((call) => call.args.newest)).toEqual(['c2', 'b2'])
  })

  it('stops at the first run that cannot be undone', async () => {
    const calls = fakeBridge({
      files: [],
      conflicts: [{ path: 'notes/b.md', reason: 'changedSince' }],
    })

    const result = await undoSittings([SITTING, older], 4)

    expect(result).toEqual({
      kind: 'conflict',
      conflicts: [{ path: 'notes/b.md', reason: 'changedSince' }],
    })
    expect(calls.filter((call) => call.command === 'git_undo_preview')).toHaveLength(1)
  })
})

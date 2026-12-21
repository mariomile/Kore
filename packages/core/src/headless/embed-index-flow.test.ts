import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { DatabaseSync, SQLInputValue } from 'node:sqlite'
import { setBridge } from '../ipc/bridge'
import { applyProjection, openMigratedIndex, project } from '../indexing/flow-test-harness'
import { embedIndexPass } from './embed-index'

/** What `kore index --embed` embeds, against a real index: never the whole vault twice a day. */
const MODEL = 'model'

let database: DatabaseSync
let disk: Map<string, string>
let read: string[]
let commands: string[]
let loads: boolean
let hasModel: boolean
let unembeddable: string | null

function write(path: string, body: string): void {
  disk.set(path, body)
  database.prepare('DELETE FROM notes WHERE path = ?').run(path)
  applyProjection(database, project(path, body, 1000))
  database.prepare('UPDATE notes SET file_hash = ? WHERE path = ?').run(body, path)
}

interface RunOptions {
  full?: boolean
  /** The process dies once the notes are indexed, before the embedding step. */
  dies?: boolean
}

/** One `kore index --embed` whose index pass writes `edits`. */
async function run(
  edits: Record<string, string> = {},
  { full = false, dies = false }: RunOptions = {},
): Promise<void> {
  read = []
  commands = []
  await embedIndexPass({
    generation: 1,
    full,
    indexNotes: () => {
      for (const [path, body] of Object.entries(edits)) {
        write(path, body)
      }
      return dies ? Promise.reject(new Error('killed')) : Promise.resolve()
    },
  })
}

beforeEach(async () => {
  vi.useFakeTimers({ now: new Date('2026-12-21T10:00:00Z'), toFake: ['Date'] })
  database = openMigratedIndex()
  disk = new Map()
  loads = true
  hasModel = true
  unembeddable = null
  setBridge({
    invoke: (command, args) => {
      commands.push(command)
      switch (command) {
        case 'db_query':
          return Promise.resolve(
            database.prepare(String(args['sql'])).all(...(args['params'] as SQLInputValue[])),
          )
        case 'index_meta_set':
          database
            .prepare('INSERT OR REPLACE INTO index_meta(key, value) VALUES (?, ?)')
            .run(String(args['key']), String(args['value']))
          return Promise.resolve(null)
        case 'vault_settings_read':
          return Promise.resolve('{}')
        case 'embed_status':
          return Promise.resolve(
            hasModel ? { status: 'unloaded', model: MODEL } : { status: 'uninitialized' },
          )
        case 'embed_ensure':
          return Promise.resolve(
            loads ? { status: 'ready', model: MODEL } : { status: 'failed', message: 'no memory' },
          )
        case 'note_read_local':
          read.push(String(args['path']))
          return Promise.resolve({ kind: 'content', content: disk.get(String(args['path'])) })
        case 'embed_texts':
          return (args['texts'] as string[]).some((text) => text.includes(unembeddable ?? '\0'))
            ? Promise.reject(new Error('runtime error'))
            : Promise.resolve((args['texts'] as string[]).map(() => [1]))
        case 'embed_apply':
        case 'embed_remove':
          return Promise.resolve(null)
        default:
          return Promise.reject(new Error(`unexpected command: ${command}`))
      }
    },
    listen: () => Promise.resolve(() => {}),
  })
  await run({ 'notes/ada.md': '# Ada\n\nPricing.\n', 'notes/bob.md': '# Bob\n\nVoice.\n' })
})

afterEach(() => {
  vi.useRealTimers()
  setBridge(null)
  database.close()
})

describe('embedIndexPass', () => {
  it('checks every note once a day, then only what a run re-indexed', async () => {
    expect(read).toEqual(['notes/ada.md', 'notes/bob.md'])

    await run()
    expect(read).toEqual([])
    expect(commands).not.toContain('embed_ensure')

    await run({ 'notes/bob.md': '# Bob\n\nVoice and WhatsApp.\n' })
    expect(read).toEqual(['notes/bob.md'])

    vi.setSystemTime(new Date('2026-12-22T10:00:00Z'))
    await run()
    expect(read).toEqual(['notes/ada.md', 'notes/bob.md'])
  })

  it('catches up on every note after a run that could not load the model', async () => {
    const said = vi.spyOn(console, 'error').mockImplementation(() => {})
    loads = false
    await run({ 'notes/bob.md': '# Bob\n\nChanged.\n' })
    expect(read).toEqual([])
    expect(said).toHaveBeenCalledWith(expect.stringContaining('no memory'))

    loads = true
    await run()
    expect(read).toEqual(['notes/ada.md', 'notes/bob.md'])
  })
  it('catches up on every note after a run that indexed notes and never embedded them', async () => {
    await expect(run({ 'notes/bob.md': '# Bob\n\nCut off.\n' }, { dies: true })).rejects.toThrow()
    await run()
    expect(read).toEqual(['notes/ada.md', 'notes/bob.md'])

    hasModel = false
    await run()
    hasModel = true
    await run()
    expect(read).toEqual([])

    hasModel = false
    await run({ 'notes/bob.md': '# Bob\n\nNo model.\n' })
    hasModel = true
    await run()
    expect(read).toEqual(['notes/ada.md', 'notes/bob.md'])
  })

  it('checks every note on a rebuild', async () => {
    await run({}, { full: true })
    expect(read).toEqual(['notes/ada.md', 'notes/bob.md'])
  })

  it('tries a note it could not embed again on the next run, alone', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    unembeddable = 'Broken'
    await run({ 'notes/bob.md': '# Bob\n\nBroken.\n' })

    unembeddable = null
    await run()
    expect(read).toEqual(['notes/bob.md'])
    await run()
    expect(read).toEqual([])
  })
})

import { afterEach, describe, expect, it } from 'vitest'
import { setBridge } from '../ipc/bridge'
import { inferDailySetup, saveDailySetup, storedDailySetup } from './daily-setup'
import { loadVaultLayout } from './load-vault-layout'
import { dailyPath } from './paths'
import { DEFAULT_VAULT_LAYOUT, setVaultLayout } from './vault-layout'

afterEach(() => {
  setBridge(null)
  setVaultLayout(DEFAULT_VAULT_LAYOUT)
})

/** A vault on a fake bridge: its notes, `.obsidian` daily settings and `.kore.json`. */
function fakeVault(notes: readonly string[], files: { dailyNotes?: string; kore?: string } = {}) {
  const vault = { kore: files.kore ?? null, writes: 0 }
  setBridge({
    listen: async () => () => {},
    invoke: async (command: string, args?: Record<string, unknown>) => {
      switch (command) {
        case 'obsidian_config_read':
          return { dailyNotes: files.dailyNotes ?? null, app: null, templates: null }
        case 'vault_settings_read':
          if (vault.kore === null) {
            throw { kind: 'notFound', message: 'no .kore.json' }
          }
          return vault.kore
        case 'vault_settings_write':
          vault.writes += 1
          vault.kore = String(args?.['contents'])
          return null
        case 'list_files':
          return notes.map((path) => ({ path, size: 1, modifiedMs: 0 }))
        default:
          throw new Error(`unexpected ${command}`)
      }
    },
  })
  return vault
}

describe('inferDailySetup', () => {
  it('finds the folder and format most notes are named by', () => {
    expect(
      inferDailySetup(['journals/2026_12_01.md', 'journals/2026_12_04.md', 'pages/Kore.md']),
    ).toEqual({ folder: 'journals', format: 'YYYY_MM_DD' })
    expect(
      inferDailySetup(['Journal/2026/11/2026-11-30.md', 'Journal/2026/12/2026-12-04.md']),
    ).toEqual({ folder: 'Journal', format: 'YYYY/MM/YYYY-MM-DD' })
  })

  it('tells day-first from month-first once a day passes 12', () => {
    const days = ['Diario/03-12-2026.md', 'Diario/04-12-2026.md']
    expect(inferDailySetup(days)?.format).toBe('DD-MM-YYYY')
    expect(inferDailySetup([...days, 'Diario/12-25-2026.md', 'Diario/12-24-2026.md'])?.format).toBe(
      'MM-DD-YYYY',
    )
  })

  it('ignores a lone dated note and impossible dates', () => {
    expect(inferDailySetup(['notes/2026-12-04.md', 'notes/Plan.md'])).toBeNull()
    expect(inferDailySetup(['x/2026-02-30.md', 'x/2026-02-31.md'])).toBeNull()
  })
})

describe('loadVaultLayout', () => {
  it('stores the setup found among the files, once', async () => {
    const vault = fakeVault(['journals/2026_12_03.md', 'journals/2026_12_04.md'])
    const layout = await loadVaultLayout(1)
    expect(layout.dailySource).toBe('files')
    expect(dailyPath('2026-12-05')).toBe('journals/2026_12_05.md')
    expect(JSON.parse(vault.kore ?? '{}')).toEqual({
      daily: { folder: 'journals', format: 'YYYY_MM_DD', detected: true },
    })
    await loadVaultLayout(1)
    expect(vault.writes).toBe(1)
  })

  it('leaves a vault on Kore’s own layout untouched', async () => {
    const vault = fakeVault(['daily/2026-12-03.md', 'daily/2026-12-04.md'])
    expect((await loadVaultLayout(1)).dailySource).toBe('kore')
    expect(vault.writes).toBe(0)
  })

  it('lets the user’s choice win over Obsidian, and forgets it on reset', async () => {
    const vault = fakeVault([], {
      dailyNotes: JSON.stringify({ folder: 'Journal/Daily', format: 'DD-MM-YYYY' }),
      kore: JSON.stringify({ integrations: {} }),
    })
    await saveDailySetup({ folder: 'Days', format: 'YYYY/MM/YYYY-MM-DD' }, 1)
    expect((await loadVaultLayout(1)).dailySource).toBe('custom')
    expect(dailyPath('2026-12-05')).toBe('Days/2026/12/2026-12-05.md')

    await saveDailySetup(null, 1)
    expect(JSON.parse(vault.kore ?? '{}')).toEqual({ integrations: {} })
    expect((await loadVaultLayout(1)).dailySource).toBe('obsidian')
    expect(dailyPath('2026-12-05')).toBe('Journal/Daily/05-12-2026.md')
  })

  it('never writes over a .kore.json it could not read', async () => {
    const vault = fakeVault(['j/2026_12_03.md', 'j/2026_12_04.md'], { kore: '<<<<<<< HEAD' })
    expect((await loadVaultLayout(1)).dailySource).toBe('kore')
    expect(vault.writes).toBe(0)
  })
})

describe('storedDailySetup', () => {
  it('reads only a well-formed entry', () => {
    expect(storedDailySetup({ daily: { folder: 'D', format: 'YYYY-MM-DD' } })).toEqual({
      folder: 'D',
      format: 'YYYY-MM-DD',
    })
    expect(storedDailySetup({ daily: 'daily' })).toBeNull()
  })
})

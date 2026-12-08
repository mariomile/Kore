import { render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { DEFAULT_VAULT_LAYOUT, setVaultLayout, type DailySetup, type VaultLayout } from '@kore/core'

const saved = vi.hoisted(() => ({ setups: [] as (DailySetup | null)[] }))
const refreshIndex = vi.hoisted(() => vi.fn())
vi.mock('@kore/core', async (original) => {
  const core = await original<typeof import('@kore/core')>()
  return {
    ...core,
    saveDailySetup: async (setup: DailySetup | null) => {
      saved.setups.push(setup)
    },
    loadVaultLayout: async (): Promise<VaultLayout> => {
      const last = saved.setups.at(-1) ?? null
      const layout: VaultLayout =
        last === null
          ? { ...core.DEFAULT_VAULT_LAYOUT, dailyFolder: 'Journal', dailySource: 'obsidian' }
          : {
              ...core.DEFAULT_VAULT_LAYOUT,
              dailyFolder: last.folder,
              dailyFormat: last.format,
              dailySource: 'custom',
            }
      core.setVaultLayout(layout)
      return layout
    },
  }
})
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/v', generation: 3 }, refreshIndex }),
}))
vi.mock('@/lib/use-today', () => ({ useToday: () => '2026-12-05' }))

const { DailyNotesSection } = await import('./daily-notes-section')

afterEach(() => {
  saved.setups = []
  setVaultLayout(DEFAULT_VAULT_LAYOUT)
})

describe('DailyNotesSection', () => {
  it('shows where the dailies were found and today’s file', async () => {
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, dailyFolder: 'Journal', dailySource: 'obsidian' })
    await render(<DailyNotesSection />)

    await expect.element(page.getByText('Found in this vault’s Obsidian settings')).toBeVisible()
    await expect.element(page.getByText('Today → Journal/2026-12-05.md')).toBeVisible()
    await expect
      .element(page.getByRole('button', { name: 'Use what Kore finds' }))
      .not.toBeInTheDocument()
  })

  it('saves a new format, then goes back to what Kore finds', async () => {
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, dailyFolder: 'Journal', dailySource: 'obsidian' })
    await render(<DailyNotesSection />)

    const format = page.getByLabelText('Daily note file name')
    await format.fill('YYYY/MM/YYYY-MM-DD')
    await userEvent.keyboard('{Enter}')
    await vi.waitFor(() =>
      expect(saved.setups).toEqual([{ folder: 'Journal', format: 'YYYY/MM/YYYY-MM-DD' }]),
    )
    await expect.element(page.getByText('Today → Journal/2026/12/2026-12-05.md')).toBeVisible()
    expect(refreshIndex).toHaveBeenCalled()

    await page.getByRole('button', { name: 'Use what Kore finds' }).click()
    await expect.element(page.getByText('Today → Journal/2026-12-05.md')).toBeVisible()
    expect(saved.setups.at(-1)).toBeNull()
  })

  it('refuses a format that cannot name one file per day', async () => {
    await render(<DailyNotesSection />)

    const format = page.getByLabelText('Daily note file name')
    await format.fill('dddd')
    await userEvent.keyboard('{Enter}')
    await expect.element(page.getByRole('alert')).toHaveTextContent(/Include YYYY/)
    expect(saved.setups).toEqual([])
  })
})

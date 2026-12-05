import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { EmbedStatus } from '@kore/core'
import { MobileSearchGroup } from './settings-search-group'

/**
 * The iPhone's semantic search settings: the switch, one status row, and the
 * question before a metered download.
 */

const state = vi.hoisted(
  (): {
    enabled: boolean
    embed: EmbedStatus
    needsConsent: boolean
    waiting: boolean
    progress: { done: number; total: number } | null
  } => ({
    enabled: false,
    embed: { status: 'uninitialized' },
    needsConsent: false,
    waiting: false,
    progress: null,
  }),
)
const updateSettings = vi.hoisted(() => vi.fn())
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({ settings: { semanticSearchEnabled: state.enabled }, updateSettings }),
}))
vi.mock('@/lib/use-embed-status', () => ({ useEmbedStatus: () => state.embed }))
const semantic = vi.hoisted(() => ({
  ensureEmbeddingsVisibly: vi.fn(async () => {}),
  retryFailedEmbeddings: vi.fn(async () => {}),
}))
vi.mock('@/lib/semantic', () => ({
  ...semantic,
  useEmbeddingBackfillProgress: () => state.progress,
}))
const download = vi.hoisted(() => ({ allowMeteredModelDownload: vi.fn() }))
vi.mock('@/lib/semantic-download', () => ({
  ...download,
  modelDownloadNeedsConsent: async () => state.needsConsent,
  useWaitingForUnmeteredNetwork: () => state.waiting,
}))

beforeEach(() => {
  state.enabled = false
  state.embed = { status: 'uninitialized' }
  state.needsConsent = false
  state.waiting = false
  state.progress = null
  updateSettings.mockClear()
  semantic.ensureEmbeddingsVisibly.mockClear()
  semantic.retryFailedEmbeddings.mockClear()
  download.allowMeteredModelDownload.mockClear()
})

describe('MobileSearchGroup', () => {
  it('turns semantic search on at once on an unmetered network', async () => {
    await render(<MobileSearchGroup />)
    await page.getByRole('switch', { name: 'Semantic search' }).click()
    await vi.waitFor(() =>
      expect(updateSettings).toHaveBeenCalledWith({ semanticSearchEnabled: true }),
    )
    expect(semantic.retryFailedEmbeddings).toHaveBeenCalled()
    expect(page.getByText('Download over cellular?').query()).toBeNull()
  })

  it('asks before downloading over cellular, and stays off on Not now', async () => {
    state.needsConsent = true
    await render(<MobileSearchGroup />)
    await page.getByRole('switch', { name: 'Semantic search' }).click()
    await expect.element(page.getByText('Download over cellular?')).toBeVisible()
    await page.getByRole('button', { name: 'Not now' }).click()
    await vi.waitFor(() => expect(page.getByText('Download over cellular?').query()).toBeNull())
    expect(updateSettings).not.toHaveBeenCalled()
    expect(download.allowMeteredModelDownload).not.toHaveBeenCalled()
  })

  it('turns on and allows the metered download when the user agrees', async () => {
    state.needsConsent = true
    await render(<MobileSearchGroup />)
    await page.getByRole('switch', { name: 'Semantic search' }).click()
    await page.getByRole('button', { name: 'Download' }).click()
    await vi.waitFor(() =>
      expect(updateSettings).toHaveBeenCalledWith({ semanticSearchEnabled: true }),
    )
    expect(download.allowMeteredModelDownload).toHaveBeenCalledTimes(1)
  })

  it('shows the download, the indexing pass, and the wait for Wi-Fi as one status', async () => {
    state.enabled = true
    state.embed = { status: 'loading', progress: { downloaded: 40, total: 100 } }
    const view = await render(<MobileSearchGroup />)
    await expect.element(page.getByText('Downloading 40%')).toBeVisible()

    state.embed = { status: 'ready', model: 'm' }
    state.progress = { done: 12, total: 80 }
    await view.rerender(<MobileSearchGroup />)
    await expect.element(page.getByText('Indexing 12 of 80')).toBeVisible()

    state.embed = { status: 'uninitialized' }
    state.waiting = true
    await view.rerender(<MobileSearchGroup />)
    await expect.element(page.getByText('Waiting for Wi-Fi')).toBeVisible()
    await page.getByRole('button', { name: 'Download now' }).click()
    expect(download.allowMeteredModelDownload).toHaveBeenCalledTimes(1)
    expect(semantic.ensureEmbeddingsVisibly).toHaveBeenCalledTimes(1)
  })

  it('offers a retry after a failed load, with the reason', async () => {
    state.enabled = true
    state.embed = { status: 'failed', message: 'network down' }
    await render(<MobileSearchGroup />)
    await expect.element(page.getByText('Couldn’t load the model: network down')).toBeVisible()
    await page.getByRole('button', { name: 'Try again' }).click()
    await vi.waitFor(() => expect(semantic.ensureEmbeddingsVisibly).toHaveBeenCalledTimes(1))
  })
})

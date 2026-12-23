import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { cleanup, render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { setBridge, type MobileStorageInfo } from '@kore/core'
import { fireEvent } from '@/test-utils/fire-event'
import { MobileOnboardingScreen } from './onboarding-screen'
import { MobileApp } from './mobile-app'

const completeOnboarding = vi.hoisted(() => vi.fn(async (_kind: string, _root?: string) => {}))
const completeOnboardingFromGithub = vi.hoisted(() =>
  vi.fn(
    async (
      _ref: { owner: string; name: string },
      _token: string | null,
      _options?: { allowPublic?: boolean },
    ) => {},
  ),
)
const storageInfo = vi.hoisted<{ current: unknown }>(() => ({ current: null }))
const storageResolving = vi.hoisted<{ current: boolean }>(() => ({ current: false }))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    platform: 'ios',
    status: 'choosing',
    graph: null,
    error: null,
    needsOnboarding: true,
    mobileStorageInfo: storageInfo.current,
    mobileStorageResolving: storageResolving.current,
    completeOnboarding,
    completeOnboardingFromGithub,
  }),
}))

vi.mock('@/lib/background-flush', () => ({ installBackgroundFlush: () => () => {} }))
vi.mock('@/mobile/use-keyboard', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/mobile/use-keyboard')>()),
  useKeyboardHeightVar: () => {},
  useKeyboardFieldReveal: () => {},
  useKeyboardCaretReveal: () => {},
}))
vi.mock('@/mobile/use-task-haptics', () => ({ useTaskCheckboxHaptics: () => {} }))
vi.mock('@/mobile/use-icloud-refresh', () => ({ useICloudRefresh: () => {} }))

function setStorage(info: MobileStorageInfo): void {
  storageInfo.current = info
}

beforeEach(() => {
  setBridge({
    invoke: async (command) => {
      if (command === 'native_handoff_status') {
        return { available: false, imported: false }
      }
      throw new Error(`unexpected command ${command}`)
    },
    listen: async () => () => {},
  })
  storageResolving.current = false
  setStorage({
    localRoot: '/Documents',
    icloudDocumentsRoot: '/iCloud/Documents',
    icloudGraphRoots: [],
  })
})

afterEach(async () => {
  await cleanup()
  setBridge(null)
  vi.clearAllMocks()
})

describe('MobileOnboardingScreen', () => {
  it('opens first-run onboarding directly from the iOS app without store access', async () => {
    setStorage({ localRoot: '/Documents', icloudDocumentsRoot: null, icloudGraphRoots: [] })
    await render(<MobileApp />)

    await page.getByRole('button', { name: 'Or, use this device only' }).click()

    await vi.waitFor(() => expect(completeOnboarding).toHaveBeenCalledWith('local'))
  })

  it('leads with iCloud sync and creates the named iCloud notes', async () => {
    await render(<MobileOnboardingScreen />)

    await expect
      .element(page.getByRole('heading', { name: 'iCloud sync', exact: true }))
      .toBeVisible()
    await expect.element(page.getByLabelText('Vault name')).toHaveValue('Notes')
    fireEvent.change(page.getByLabelText('Vault name'), { target: { value: 'Journal' } })
    await page.getByRole('button', { name: 'Set up vault' }).click()

    await vi.waitFor(() =>
      expect(completeOnboarding).toHaveBeenCalledWith('icloud', '/iCloud/Documents/Journal'),
    )
  })

  it('lists every container graph while keeping create available', async () => {
    setStorage({
      localRoot: '/Documents',
      icloudDocumentsRoot: '/iCloud/Documents',
      icloudGraphRoots: ['/iCloud/Documents/Notes', '/iCloud/Documents/Work'],
    })
    await render(<MobileOnboardingScreen />)

    await expect
      .element(page.getByText('We found notes in iCloud Drive. Continue with one, or start fresh.'))
      .toBeVisible()
    await expect.element(page.getByText('Start fresh', { exact: true })).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'Continue with Notes' })).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'Set up vault' })).toBeDisabled()
    await page.getByRole('button', { name: 'Continue with Work' }).click()

    await vi.waitFor(() =>
      expect(completeOnboarding).toHaveBeenCalledWith('icloud', '/iCloud/Documents/Work'),
    )
  })

  it('creates a new iCloud graph alongside existing ones', async () => {
    setStorage({
      localRoot: '/Documents',
      icloudDocumentsRoot: '/iCloud/Documents',
      icloudGraphRoots: ['/iCloud/Documents/Notes'],
    })
    await render(<MobileOnboardingScreen />)

    fireEvent.change(page.getByLabelText('Vault name'), { target: { value: 'Journal' } })
    await page.getByRole('button', { name: 'Set up vault' }).click()

    await vi.waitFor(() =>
      expect(completeOnboarding).toHaveBeenCalledWith('icloud', '/iCloud/Documents/Journal'),
    )
  })

  it('keeps the on-device choice as a quiet secondary path', async () => {
    await render(<MobileOnboardingScreen />)

    expect(page.getByText(/Your notes are plain markdown files/i).query()).toBeNull()
    expect(
      page.getByText('No iCloud sync. You can add GitHub later from Settings.').query(),
    ).toBeNull()
    await page.getByRole('button', { name: 'Or, use this device only' }).click()

    await vi.waitFor(() => expect(completeOnboarding).toHaveBeenCalledWith('local'))
  })

  it('shows the iCloud section as pending while the container resolves', async () => {
    // Fresh install: the sandbox root is seeded instantly but the container
    // lookup is still running — the iCloud card must read as loading, not as
    // signed-out, and the create form must wait for the real listing.
    storageResolving.current = true
    setStorage({ localRoot: '/Documents', icloudDocumentsRoot: null, icloudGraphRoots: [] })
    await render(<MobileOnboardingScreen />)

    await expect
      .element(page.getByRole('heading', { name: 'iCloud sync', exact: true }))
      .toBeVisible()
    await expect.element(page.getByText('Checking iCloud Drive…')).toBeVisible()
    expect(page.getByRole('button', { name: 'Set up vault' }).query()).toBeNull()
    expect(page.getByText(/Sign in to iCloud/).query()).toBeNull()
    // The on-device path stays live — its root is already known.
    await expect
      .element(page.getByRole('button', { name: 'Or, use this device only' }))
      .toBeEnabled()
  })

  it('keeps the iCloud recommendation visible when iCloud is unavailable', async () => {
    setStorage({ localRoot: '/Documents', icloudDocumentsRoot: null, icloudGraphRoots: [] })
    await render(<MobileOnboardingScreen />)

    await expect
      .element(page.getByRole('heading', { name: 'iCloud sync', exact: true }))
      .toBeVisible()
    await expect
      .element(page.getByText('Turn on iCloud Drive to keep your notes synced between devices.'))
      .toBeVisible()
    await expect
      .element(page.getByText('Sign in to iCloud on this device, then reopen Kore T.'))
      .toBeVisible()
    await expect
      .element(page.getByRole('button', { name: 'Or, use this device only' }))
      .toBeVisible()
  })

  it('opens a vault from GitHub through its own sheet', async () => {
    const queryClient = new QueryClient()
    await render(
      <QueryClientProvider client={queryClient}>
        <MobileOnboardingScreen />
      </QueryClientProvider>,
    )

    await page.getByRole('button', { name: 'Open a vault from GitHub' }).click()
    await page.getByLabelText('Repository').fill('https://github.com/alex/brain')
    await page.getByLabelText('Token').fill('github_pat_abc')
    await page.getByRole('button', { name: 'Open', exact: true }).click()

    await vi.waitFor(() =>
      expect(completeOnboardingFromGithub).toHaveBeenCalledWith(
        { owner: 'alex', name: 'brain' },
        'github_pat_abc',
        { allowPublic: false },
      ),
    )
    expect(completeOnboarding).not.toHaveBeenCalled()
  })

  it('does not expose folder language in the primary first-run path', async () => {
    await render(<MobileOnboardingScreen />)

    expect(page.getByText(/folder/i).query()).toBeNull()
  })
})

import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { cleanup, render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import {
  DEFAULT_SETTINGS,
  getConflictedNotes,
  THEME_PREFERENCE_IDS,
  type AppPlatform,
  type CloudSyncStatus,
  type GraphInfo,
  type KoreCloudAccess,
  type Settings,
} from '@kore/core'
import type { BackupState } from '@/lib/backup-controller'
import { expectLocatorToHaveCount } from '@/test-utils/expect'
import '@/test-utils/locator'
import type { SettingsGroupId } from '@/components/settings/sections'
import { MobileSettings } from './settings'

/**
 * The mobile Settings screen (the pushed card that replaced the bottom
 * sheet): the graph row disclosing into the Graphs screen, appearance and
 * editor preferences writing the shared settings document, the backup group's
 * plain-language status + Disconnect through the backup controller, and
 * graceful degradation where no SyncProvider is mounted.
 */

vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  hasBridge: () => true,
  listNotes: vi.fn(async () => [{ path: 'notes/a.md' }, { path: 'notes/b.md' }]),
  getConflictedNotes: vi.fn(async () => []),
}))

const graphState = vi.hoisted(() => ({
  mobileStorageKind: 'icloud' as 'icloud' | 'local' | null,
  platform: undefined as AppPlatform | undefined,
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    graph: { root: '/g', name: 'Field Notes', generation: 1 } as GraphInfo,
    mobileStorageKind: graphState.mobileStorageKind,
    platform: graphState.platform,
  }),
}))
vi.mock('@/hooks/use-app-version', () => ({
  useAppVersion: () => '1.2.3-beta.4',
}))

const openUrl = vi.hoisted(() => vi.fn(() => Promise.resolve()))
vi.mock('@tauri-apps/plugin-opener', () => ({ openUrl }))

const settingsState = vi.hoisted(() => ({ current: {} as Settings }))
const updateSettings = vi.hoisted(() => vi.fn())
// Routed through the `updateSettings` spy (see beforeEach) so prompt-list
// edits assert on the patch their functional update produces.
const updateSettingsWith = vi.hoisted(() => vi.fn())
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: settingsState.current,
    updateSettings,
    updateSettingsWith,
  }),
}))

const navigate = vi.hoisted(() => vi.fn())
const back = vi.hoisted(() => vi.fn())
vi.mock('@/routing/router', () => ({
  useRouter: () => ({ navigate, back, canBack: true }),
}))

const sync = vi.hoisted(() => ({
  value: null as {
    backup: BackupState
    disconnectGraph: () => Promise<void>
    signOut: () => Promise<void>
    backUpNow?: () => Promise<void>
  } | null,
}))
vi.mock('@/providers/sync-provider', () => ({
  useSyncContext: () => sync.value,
}))

const cloud = vi.hoisted(() => ({
  value: null as { access: KoreCloudAccess | null; status: CloudSyncStatus | null } | null,
}))
vi.mock('@/providers/cloud-sync-provider', () => ({
  useCloudSync: () => cloud.value,
}))

// The prompt editor's state and save wiring render through this open-state shell.
vi.mock('@/components/ui/drawer', () => ({
  Drawer: ({ open, children }: { open?: boolean; children?: import('react').ReactNode }) =>
    open ? <div data-testid="drawer">{children}</div> : null,
  DrawerContent: ({ children }: { children?: import('react').ReactNode }) => <div>{children}</div>,
  DrawerBody: ({ children }: { children?: import('react').ReactNode }) => <div>{children}</div>,
  DrawerTitle: ({ children }: { children?: import('react').ReactNode }) => <h2>{children}</h2>,
}))

// The sheet itself is covered by connect-github-drawer.test.tsx; the screen
// test only cares that Settings opens it.
vi.mock('@/mobile/connect-github-drawer', () => ({
  ConnectGithubDrawer: ({ open }: { open: boolean }) =>
    open ? <div>connect-github-sheet</div> : null,
}))

function connected(status: Extract<BackupState, { phase: 'connected' }>['status']): BackupState {
  return {
    phase: 'connected',
    remoteUrl: 'https://github.com/alex/notes.git',
    repo: { owner: 'alex', name: 'notes' },
    status,
  }
}

function syncActions() {
  return { disconnectGraph: vi.fn(async () => {}), signOut: vi.fn(async () => {}) }
}

let queryClient: QueryClient

beforeEach(async () => {
  await page.viewport(375, 700)
  queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  settingsState.current = { ...DEFAULT_SETTINGS }
  graphState.mobileStorageKind = 'icloud'
  graphState.platform = undefined
  cloud.value = null
  sync.value = { ...syncActions(), backup: connected({ state: 'idle' }) }
  vi.mocked(getConflictedNotes).mockResolvedValue([])
  updateSettingsWith.mockImplementation((updater: (current: Settings) => Partial<Settings>) => {
    updateSettings(updater(settingsState.current))
  })
})

afterEach(async () => {
  await cleanup()
  queryClient.clear()
  vi.clearAllMocks()
})

function mount(group: SettingsGroupId | null = null) {
  return render(
    <QueryClientProvider client={queryClient}>
      <div style={{ height: '100dvh' }}>
        <MobileSettings group={group} />
      </div>
    </QueryClientProvider>,
  )
}

describe('MobileSettings', () => {
  it('lists the pages under the vault and opens one as its own card', async () => {
    await mount()

    for (const title of [
      'Sync',
      'AI in Kore',
      'Other AIs',
      'Connected apps',
      'Appearance',
      'Writing',
      'About Kore',
    ]) {
      await expect
        .element(page.getByRole('button', { name: new RegExp(`^${title}`) }))
        .toBeVisible()
    }
    await userEvent.click(page.getByRole('button', { name: /^Writing/ }))

    expect(navigate).toHaveBeenCalledWith({
      kind: 'settings',
      group: 'writing',
    })
  })

  it('names Kore Cloud on the Sync row when it carries the vault without GitHub', async () => {
    cloud.value = {
      access: {
        url: 'https://kore.example',
        key: 'k',
        vaultRoot: '/g',
        role: 'device',
        deviceId: 'd1',
      },
      status: { state: 'idle', syncedAt: 1 },
    }
    sync.value = { ...syncActions(), backup: { phase: 'disconnected' } }
    await mount()

    await expect
      .element(page.getByRole('button', { name: /^Sync/ }))
      .toHaveTextContent(/Kore Cloud/)
  })

  it('says Off on the Sync row only when nothing syncs the vault', async () => {
    graphState.mobileStorageKind = 'local'
    sync.value = { ...syncActions(), backup: { phase: 'disconnected' } }
    await mount()

    await expect.element(page.getByRole('button', { name: /^Sync/ })).toHaveTextContent(/Off/)
  })

  it('keeps settings scrollable within the mobile viewport', async () => {
    await page.viewport(375, 420)
    await mount('ai')
    const main = page.getByRole('main').element()
    expect(main.scrollHeight).toBeGreaterThan(main.clientHeight)
    main.scrollTop = main.scrollHeight
    expect(main.scrollTop).toBeGreaterThan(0)
    const last = page.getByRole('button', { name: 'Add prompt' }).element()
    expect(last.getBoundingClientRect().bottom).toBeLessThanOrEqual(window.innerHeight)
  })

  it('filters settings by section and row labels', async () => {
    const user = userEvent
    await mount()

    const search = page.getByRole('searchbox', { name: 'Search settings' })
    await user.fill(search, 'privacy')

    await expect.element(page.getByText('About', { exact: true })).toBeVisible()
    await expect.element(page.getByText('Graph', { exact: true })).not.toBeInTheDocument()

    await user.fill(search, 'not a setting')
    await expect.element(page.getByText('No settings found')).toBeVisible()
  })

  it('finds Appearance by every named theme', async () => {
    const user = userEvent
    await mount()

    for (const theme of ['Ink', 'Paper', 'Midnight']) {
      await user.fill(page.getByRole('searchbox', { name: 'Search settings' }), theme)
      await expect.element(page.getByText('Theme and text', { exact: true })).toBeVisible()
      await expect.element(page.getByText('Graph', { exact: true })).not.toBeInTheDocument()
    }
  })

  it('has no purchase or subscription actions on iOS', async () => {
    graphState.platform = 'ios'
    await mount()

    await expect.element(page.getByText('Subscription', { exact: true })).not.toBeInTheDocument()
    await expect
      .element(
        page.getByRole('button', {
          name: /Upgrade to Pro|Restore Purchases|Manage Subscription/,
        }),
      )
      .not.toBeInTheDocument()
    await expect.element(page.getByText('Field Notes')).toBeVisible()
  })

  it('discloses the graph row into the Graphs screen', async () => {
    const user = userEvent
    await mount('vault')

    const graphRow = page.getByRole('button', { name: /Field Notes/ })
    await expect.element(graphRow).toHaveTextContent('iCloud Drive')
    await user.click(graphRow)

    expect(navigate).toHaveBeenCalledWith({ kind: 'graphs' })
  })

  it('opens the privacy policy from the About group', async () => {
    const user = userEvent
    await mount('about')

    await user.click(page.getByRole('button', { name: 'Privacy Policy' }))

    expect(openUrl).toHaveBeenCalledWith(
      'https://github.com/mariomile/Kore/blob/master/docs/privacy.md',
    )
  })

  it('writes appearance choices to the settings document', async () => {
    const user = userEvent
    await mount('appearance')

    await user.click(page.getByRole('radio', { name: 'Dark' }))
    expect(updateSettings).toHaveBeenCalledWith({ theme: 'dark' })

    await user.click(page.getByRole('radio', { name: 'Large' }))
    expect(updateSettings).toHaveBeenCalledWith({ editorTextSize: 'large' })

    await user.click(page.getByRole('radio', { name: 'Space' }))
    expect(updateSettings).toHaveBeenCalledWith({ theme: 'space' })

    await user.click(page.getByRole('radio', { name: 'Teal' }))
    expect(updateSettings).toHaveBeenCalledWith({ accentColor: 'teal' })

    await user.click(page.getByRole('radio', { name: 'Serif' }))
    expect(updateSettings).toHaveBeenCalledWith({ editorFontFamily: 'serif' })

    await user.click(page.getByRole('radio', { name: 'Relaxed' }))
    expect(updateSettings).toHaveBeenCalledWith({
      editorLineSpacing: 'relaxed',
    })
  })

  // The theme chips are derived from the schema's id list; this fails if the
  // picker ever goes back to a hand-written subset and drops a variant, as it
  // did for the two sober neutrals.
  it('offers every theme the schema defines', async () => {
    await mount('appearance')

    const themes = page.getByRole('radiogroup', { name: 'Theme' })
    await expectLocatorToHaveCount(themes.getByRole('radio'), THEME_PREFERENCE_IDS.length)
    await expect.element(themes.getByRole('radio', { name: 'Ash' })).toBeVisible()
    await expect.element(themes.getByRole('radio', { name: 'Graphite' })).toBeVisible()
  })

  // 'Small' is also a text-size step, so both queries scope to their group.
  it('writes the corner radius', async () => {
    const user = userEvent
    await mount('appearance')

    const corners = page.getByRole('radiogroup', { name: 'Corners' })
    await user.click(corners.getByRole('radio', { name: 'Round' }))
    expect(updateSettings).toHaveBeenCalledWith({ uiRadius: 'round' })

    await user.click(corners.getByRole('radio', { name: 'Small' }))
    expect(updateSettings).toHaveBeenCalledWith({ uiRadius: 'small' })
  })

  it('animates the inline segmented control and respects Reduce Motion', async () => {
    await mount('appearance')

    const textSize = page.getByRole('radiogroup', { name: 'Text size' })
    const indicator = textSize.element().querySelector<HTMLElement>('[data-sliding-indicator]')
    expect(indicator).not.toBeNull()
    expect(indicator?.style.transform).not.toBe('')
    expect(indicator?.classList.contains('motion-reduce:transition-none')).toBe(true)
  })

  it('toggles the editor switches', async () => {
    const user = userEvent
    await mount('writing')

    await user.click(page.getByRole('switch', { name: 'Smooth caret animation' }))
    expect(updateSettings).toHaveBeenCalledWith({
      editorSmoothCaretAnimation: false,
    })

    await user.click(page.getByRole('switch', { name: 'Start with a bullet' }))
    expect(updateSettings).toHaveBeenCalledWith({ editorDefaultBullet: false })

    await user.click(page.getByRole('switch', { name: 'Bullet after a heading' }))
    expect(updateSettings).toHaveBeenCalledWith({
      editorBulletAfterHeading: false,
    })
  })

  it('toggles audio transcription formatting', async () => {
    const user = userEvent
    await mount('ai')

    const toggle = page.getByRole('switch', {
      name: 'Transcription auto-format',
    })
    const descriptionId = toggle.element().getAttribute('aria-describedby')
    expect(descriptionId).not.toBeNull()
    expect(document.getElementById(descriptionId ?? '')?.textContent).toContain(
      'Uses AI to add punctuation, paragraphs, and light Markdown',
    )

    await user.click(toggle)

    expect(updateSettings).toHaveBeenCalledWith({ transcriptionFormat: false })
  })

  it('edits the AI chat system prompt', async () => {
    const user = userEvent
    await mount('ai')

    await user.click(page.getByRole('button', { name: /Instructions.*Default/ }))
    const textarea = page.getByRole('textbox', {
      name: 'Instructions',
    })
    await user.type(textarea, 'Challenge my assumptions.')
    await user.click(page.getByRole('button', { name: 'Save' }))

    expect(updateSettings).toHaveBeenCalledWith({
      chatSystemPrompt: 'Challenge my assumptions.',
    })
  })

  it('tracks a prompt that hydrates while its editor is open', async () => {
    const user = userEvent
    const view = await mount('ai')
    await user.click(page.getByRole('button', { name: /Instructions.*Default/ }))

    settingsState.current = {
      ...settingsState.current,
      chatSystemPrompt: 'Persisted instructions loaded from disk.',
    }
    await view.rerender(
      <QueryClientProvider client={queryClient}>
        <div style={{ height: '100dvh' }}>
          <MobileSettings group="ai" />
        </div>
      </QueryClientProvider>,
    )

    const textarea = page.getByRole('textbox', {
      name: 'Instructions',
    })
    await expect.element(textarea).toHaveValue('Persisted instructions loaded from disk.')
    await user.click(page.getByRole('button', { name: 'Save' }))
    expect(updateSettings).toHaveBeenCalledWith({
      chatSystemPrompt: 'Persisted instructions loaded from disk.',
    })
  })

  it('restores the default prompt immediately from the mobile editor', async () => {
    const user = userEvent
    settingsState.current = {
      ...settingsState.current,
      chatSystemPrompt: 'Always answer in haiku.',
    }
    await mount('ai')

    await user.click(page.getByRole('button', { name: /Instructions.*Custom/ }))
    await user.click(page.getByRole('button', { name: 'Use default' }))

    expect(updateSettings).toHaveBeenCalledWith({ chatSystemPrompt: '' })
    await expect
      .element(page.getByRole('textbox', { name: 'Instructions' }))
      .not.toBeInTheDocument()
  })

  it('adds a saved AI prompt from the AI prompts group', async () => {
    const user = userEvent
    await mount('ai')

    await user.click(page.getByRole('button', { name: 'Add prompt' }))
    const sheet = page.getByTestId('drawer')
    await user.fill(sheet.getByRole('textbox', { name: 'Label' }), 'Shorten')
    await user.fill(sheet.getByRole('textbox', { name: 'Prompt' }), 'Shorten: {{selectedText}}')
    await user.click(sheet.getByRole('button', { name: 'Add prompt' }))

    expect(updateSettings).toHaveBeenCalledWith({
      aiPrompts: [
        expect.objectContaining({
          label: 'Shorten',
          body: 'Shorten: {{selectedText}}',
          mode: 'replace',
        }),
      ],
    })
  })

  it('edits a saved AI prompt through its row', async () => {
    const user = userEvent
    const saved = {
      id: 'p1',
      label: 'Translate to French',
      body: 'Translate: {{selectedText}}',
      mode: 'replace' as const,
    }
    settingsState.current = { ...settingsState.current, aiPrompts: [saved] }
    await mount('ai')

    await user.click(page.getByRole('button', { name: 'Translate to French' }))
    const sheet = page.getByTestId('drawer')
    await user.fill(sheet.getByRole('textbox', { name: 'Label' }), 'Translate to German')
    await user.click(sheet.getByRole('button', { name: 'Save' }))

    expect(updateSettings).toHaveBeenCalledWith({
      aiPrompts: [{ ...saved, label: 'Translate to German' }],
    })
  })

  it('removes a saved AI prompt from the edit sheet', async () => {
    const user = userEvent
    settingsState.current = {
      ...settingsState.current,
      aiPrompts: [{ id: 'p1', label: 'Shorten', body: 'Shorten this.', mode: 'replace' }],
    }
    await mount('ai')

    await user.click(page.getByRole('button', { name: 'Shorten' }))
    await user.click(page.getByTestId('drawer').getByRole('button', { name: 'Remove' }))

    expect(updateSettings).toHaveBeenCalledWith({ aiPrompts: [] })
  })

  it('shows the connected repo and the live plain-language status', async () => {
    await mount('sync')

    await expect.element(page.getByText('alex/notes')).toBeVisible()
    await expect.element(page.getByText('Synced', { exact: true })).toBeVisible()
    // Never git terms.
    await expect.element(page.getByText(/commit|branch|merge|push|pull/i)).not.toBeInTheDocument()
  })

  it('offers Sync now when sync needs attention and runs a cycle', async () => {
    const user = userEvent
    const backUpNow = vi.fn(async () => {})
    sync.value = {
      backup: connected({
        state: 'error',
        errorKind: 'other',
        message: "the vault's history is busy with another save; Kore will try again on its own",
      }),
      disconnectGraph: vi.fn(async () => {}),
      signOut: vi.fn(async () => {}),
      backUpNow,
    }
    await mount('sync')

    await user.click(page.getByRole('button', { name: 'Sync now' }))

    await vi.waitFor(() => expect(backUpNow).toHaveBeenCalledTimes(1))
  })

  it('hides Sync now while everything is in sync', async () => {
    await mount('sync')

    await expect.element(page.getByText('alex/notes')).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'Sync now' })).not.toBeInTheDocument()
  })

  it('routes Disconnect through the backup controller and signs out', async () => {
    const user = userEvent
    await mount('sync')

    await user.click(page.getByRole('button', { name: 'Disconnect GitHub' }))

    await vi.waitFor(() => {
      expect(sync.value?.disconnectGraph).toHaveBeenCalledTimes(1)
      expect(sync.value?.signOut).toHaveBeenCalledTimes(1)
    })
  })

  it('offers Connect GitHub for a disconnected local graph and opens the sheet', async () => {
    const user = userEvent
    graphState.mobileStorageKind = 'local'
    sync.value = {
      backup: { phase: 'disconnected' },
      disconnectGraph: vi.fn(async () => {}),
      signOut: vi.fn(async () => {}),
    }
    await mount('sync')

    await expect
      .element(page.getByText('Sync notes with Kore on your other devices.'))
      .toBeVisible()
    await user.click(page.getByRole('button', { name: 'Connect GitHub' }))

    await expect.element(page.getByText('connect-github-sheet')).toBeVisible()
  })

  it('hides the connect row once the local graph is connected', async () => {
    graphState.mobileStorageKind = 'local'
    await mount('sync')

    await expect.element(page.getByText('alex/notes')).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'Disconnect GitHub' })).toBeVisible()
    await expect
      .element(page.getByRole('button', { name: 'Connect GitHub', exact: true }))
      .not.toBeInTheDocument()
  })

  it('never offers connect for iCloud graphs — they sync through the container', async () => {
    sync.value = {
      backup: { phase: 'disconnected' },
      disconnectGraph: vi.fn(async () => {}),
      signOut: vi.fn(async () => {}),
    }
    await mount('sync')

    await expect
      .element(page.getByRole('button', { name: 'Connect GitHub' }))
      .not.toBeInTheDocument()
    await expect.element(page.getByText('Backup')).not.toBeInTheDocument()
  })

  it('waits out the loading phase — no connect row that could flash', async () => {
    graphState.mobileStorageKind = 'local'
    sync.value = {
      backup: { phase: 'loading' },
      disconnectGraph: vi.fn(async () => {}),
      signOut: vi.fn(async () => {}),
    }
    await mount('sync')

    await expect
      .element(page.getByRole('button', { name: 'Connect GitHub' }))
      .not.toBeInTheDocument()
    await expect.element(page.getByText('Backup')).not.toBeInTheDocument()
  })

  it('shows today’s meetings on iOS', async () => {
    graphState.platform = 'ios'
    await mount('integrations')

    await expect.element(page.getByText('Show today’s meetings')).toBeVisible()
  })

  it('hides calendar settings off iOS', async () => {
    await mount('integrations')

    await expect.element(page.getByText('Show today’s meetings')).not.toBeInTheDocument()
  })

  it('degrades to the local groups where no sync lifecycle is mounted', async () => {
    sync.value = null
    await mount()

    await expect.element(page.getByText('Field Notes')).toBeVisible()
    await expect.element(page.getByText('1.2.3')).toBeVisible()
    await expect.element(page.getByText(/^2 notes/)).toBeVisible()
    await expect.element(page.getByText('Synced', { exact: true })).not.toBeInTheDocument()
    await expect
      .element(page.getByRole('button', { name: 'Disconnect GitHub' }))
      .not.toBeInTheDocument()
  })
})

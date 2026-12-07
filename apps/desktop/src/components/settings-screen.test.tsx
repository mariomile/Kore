import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import type { Locator } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { DEFAULT_SETTINGS, setBridge, type EmbedStatus, type GraphInfo } from '@kore/core'
import { formatFullDate } from '@/lib/dates'
import { resetOperations } from '@/lib/operations'
import { NoteTemplatesProvider } from '@/providers/note-templates-provider'
import { ShortcutsProvider } from '@/providers/shortcuts-provider'
import { SettingsProvider } from '@/providers/settings-provider'
import { UpdateProvider } from '@/providers/update-provider'
import { RouterProvider, useRouter } from '@/routing/router'
import { expectLocatorToHaveCount } from '@/test-utils/expect'
import { ShortcutsDialog } from './shortcuts-dialog'
import { SettingsScreen } from './settings-screen'

// The rebuild-index field reads the open index generation — and the Backup
// section the open graph + sync state — from per-graph providers the screen
// tests don't mount, so stub both hooks (backup disconnected).
const graph = vi.hoisted(() => ({
  current: null as GraphInfo | null,
  indexGeneration: 7 as number | null,
  forget: vi.fn<(root: string) => Promise<void>>(async () => {}),
  deleteGraph: vi.fn<() => Promise<void>>(async () => {}),
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    graph: graph.current,
    indexGeneration: graph.indexGeneration,
    forget: graph.forget,
    deleteGraph: graph.deleteGraph,
  }),
}))
vi.mock('@/providers/sync-provider', () => {
  const sync = {
    backup: { phase: 'disconnected' },
    connectNewRepo: async () => {},
    connectExistingRepo: async () => 'connected',
    disconnectGraph: async () => {},
    signOut: async () => {},
    backUpNow: async () => {},
    confirmDeletions: async () => {},
  }
  return { useSync: () => sync, useSyncContext: () => sync }
})
// The update field gates on the native shell, which the test browser is not.
vi.mock('@/lib/platform', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/platform')>()),
  isNativeShell: () => true,
}))
// The native shell is on, so pin the window role instead of reading Tauri's
// window metadata, which the test browser does not have.
vi.mock('@/lib/windows/window-role', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/windows/window-role')>()),
  isMainWindow: () => true,
  requireMainWindow: () => true,
}))

let stored: Record<string, unknown>
let saved: unknown[]
let invoked: string[]
let embedStatus: EmbedStatus

function installFakeBridge(): void {
  saved = []
  invoked = []
  setBridge({
    invoke: async (command, args) => {
      invoked.push(command)
      switch (command) {
        case 'settings_load':
          return stored
        case 'settings_save':
          saved.push(args['settings'])
          return null
        case 'embed_status':
        case 'embed_ensure':
          return embedStatus
        case 'list_files':
          return []
        case 'db_query':
          return [] // the Note templates section lists `kind = 'template'` rows
        case 'vault_scan_stats':
          return { notes: 50, attachments: 0, skipped: 0 }
        default:
          return null
      }
    },
    listen: async () => () => {},
  })
}

let queryClient: QueryClient

async function renderScreen(settingsPage = 'Sync') {
  const view = await render(
    <QueryClientProvider client={queryClient}>
      <SettingsProvider>
        <UpdateProvider autoCheck={false}>
          {/* The Note templates section opens files (router) and shares the
              "New template" dialog state (templates provider). */}
          <RouterProvider>
            <ShortcutsProvider>
              <NoteTemplatesProvider>
                <SettingsScreen />
                <ShortcutsDialog />
              </NoteTemplatesProvider>
            </ShortcutsProvider>
          </RouterProvider>
        </UpdateProvider>
      </SettingsProvider>
    </QueryClientProvider>,
  )
  if (settingsPage !== 'Sync') {
    await page.getByRole('button', { name: settingsPage, exact: true }).click()
  }
  return view
}

function radio(name: RegExp): Locator {
  return page.getByRole('radio', { name })
}

/** Clicks a radio's option card — the `<input>` itself is `sr-only`. */
async function pickRadio(name: RegExp): Promise<void> {
  const label = radio(name).element().closest('label')
  if (!(label instanceof HTMLLabelElement)) {
    throw new TypeError('expected the radio to sit inside its option card')
  }
  await userEvent.click(label)
}

beforeEach(() => {
  stored = {}
  embedStatus = { status: 'uninitialized' }
  graph.current = null
  graph.indexGeneration = 7
  graph.forget.mockClear()
  graph.deleteGraph.mockClear()
  queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false, staleTime: Infinity } },
  })
  installFakeBridge()
})

afterEach(() => {
  vi.useRealTimers()
  setBridge(null)
  queryClient.clear()
})

describe('SettingsScreen', () => {
  it('uses the local sidebar to switch between settings pages', async () => {
    await renderScreen()
    await expect.element(page.getByRole('heading', { name: 'Sync', exact: true })).toBeVisible()
    expect(page.getByRole('region', { name: 'Who answers' }).query()).toBeNull()

    await page.getByRole('button', { name: 'AI in Kore', exact: true }).click()

    await expect
      .element(page.getByRole('heading', { name: 'AI in Kore', exact: true }))
      .toBeVisible()
    await expect.element(page.getByRole('region', { name: 'Who answers' })).toBeVisible()
    expect(page.getByRole('region', { name: 'Appearance' }).query()).toBeNull()
  })

  it('opens the Other AIs page from the settings navigator', async () => {
    await renderScreen('Other AIs')
    await expect
      .element(page.getByRole('heading', { name: 'Other AIs', exact: true }))
      .toBeVisible()
    await expect
      .element(page.getByRole('region', { name: 'What they know about you' }))
      .toBeVisible()
    await expect.element(page.getByRole('button', { name: /About you/ })).toBeVisible()
  })

  it('opens Settings on the Other AIs page when the route names that group', async () => {
    await render(
      <QueryClientProvider client={queryClient}>
        <SettingsProvider>
          <UpdateProvider autoCheck={false}>
            <RouterProvider initialRoute={{ kind: 'settings', group: 'agents' }}>
              <ShortcutsProvider>
                <NoteTemplatesProvider>
                  <SettingsScreen />
                </NoteTemplatesProvider>
              </ShortcutsProvider>
            </RouterProvider>
          </UpdateProvider>
        </SettingsProvider>
      </QueryClientProvider>,
    )

    await expect
      .element(page.getByRole('heading', { name: 'Other AIs', exact: true }))
      .toBeVisible()
    await expect.element(page.getByRole('button', { name: /About you/ })).toBeVisible()
  })

  it('closes to today when nothing is behind the page', async () => {
    function RouteProbe() {
      const { route } = useRouter()
      return <output data-testid="route">{route.kind}</output>
    }
    await render(
      <QueryClientProvider client={queryClient}>
        <SettingsProvider>
          <UpdateProvider autoCheck={false}>
            <RouterProvider initialRoute={{ kind: 'settings' }}>
              <ShortcutsProvider>
                <NoteTemplatesProvider>
                  <SettingsScreen />
                  <RouteProbe />
                </NoteTemplatesProvider>
              </ShortcutsProvider>
            </RouterProvider>
          </UpdateProvider>
        </SettingsProvider>
      </QueryClientProvider>,
    )

    await expect.element(page.getByTestId('route')).toHaveTextContent('settings')
    await page.getByRole('button', { name: 'Close settings' }).click()
    await expect.element(page.getByTestId('route')).toHaveTextContent('today')
  })

  it('Close leaves Settings after switching pages', async () => {
    function RouteProbe() {
      const { route } = useRouter()
      return <output data-testid="route">{route.kind}</output>
    }
    await render(
      <QueryClientProvider client={queryClient}>
        <SettingsProvider>
          <UpdateProvider autoCheck={false}>
            <RouterProvider initialRoute={{ kind: 'settings' }}>
              <ShortcutsProvider>
                <NoteTemplatesProvider>
                  <SettingsScreen />
                  <RouteProbe />
                </NoteTemplatesProvider>
              </ShortcutsProvider>
            </RouterProvider>
          </UpdateProvider>
        </SettingsProvider>
      </QueryClientProvider>,
    )

    await page.getByRole('button', { name: 'Other AIs', exact: true }).click()
    await expect
      .element(page.getByRole('heading', { name: 'Other AIs', exact: true }))
      .toBeVisible()
    await page.getByRole('button', { name: 'Close settings' }).click()
    await expect.element(page.getByTestId('route')).toHaveTextContent('today')
  })

  it('shows update controls when the native bridge is available', async () => {
    await renderScreen('About Kore')
    await expect
      .element(page.getByRole('button', { name: /check for updates/i }))
      .toBeInTheDocument()
  })

  it('persists the default-on transcription auto-format preference', async () => {
    await renderScreen('AI in Kore')
    const toggle = page.getByRole('switch', {
      name: /transcription auto-format/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')
    const descriptionId = toggle.element().getAttribute('aria-describedby')
    expect(descriptionId).not.toBeNull()
    expect(document.getElementById(descriptionId ?? '')?.textContent).toContain(
      'Use AI to add punctuation, paragraphs, and light Markdown',
    )

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ transcriptionFormat: false }))
  })

  it('reflects a persisted transcription auto-format opt-out', async () => {
    stored = { transcriptionFormat: false }
    await renderScreen('AI in Kore')

    const toggle = page.getByRole('switch', {
      name: /transcription auto-format/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
  })

  it('offers a transcription model per configured provider, and persists the pick', async () => {
    stored = {
      aiProviders: [{ id: 'p1', provider: 'openai', label: 'OpenAI', model: 'gpt-5.6-sol' }],
    }
    await renderScreen('AI in Kore')

    const picker = page.getByRole('combobox', {
      name: /openai transcription model/i,
    })
    // Nothing chosen yet, so the picker shows the app's built-in default — by
    // the label from the transcription list, not the chat catalog's fallback
    // to the raw id.
    await expect.element(picker).toHaveTextContent('GPT-4o mini Transcribe')

    await picker.click()
    await page.getByRole('option', { name: /whisper/i }).click()

    await vi.waitFor(() =>
      expect(saved.at(-1)).toMatchObject({
        transcriptionModels: { openai: 'whisper-1', google: '' },
      }),
    )
  })

  it('points at AI providers when none can transcribe', async () => {
    await renderScreen('AI in Kore')
    await expect
      .element(page.getByText(/add an openai or google provider under ai providers/i))
      .toBeVisible()
  })

  it('confirms before forgetting the open graph from saved graphs', async () => {
    graph.current = { root: '/graphs/work', name: 'Work', generation: 1 }
    await renderScreen('Vault')

    const section = page.getByRole('region', { name: 'Danger zone' })
    await section.getByRole('button', { name: /forget vault/i }).click()

    const dialog = page.getByRole('dialog', { name: /forget vault/i })
    await expect.element(dialog.getByText('/graphs/work')).toBeInTheDocument()
    expect(graph.forget).not.toHaveBeenCalled()

    await dialog.getByRole('button', { name: /forget vault/i }).click()

    await vi.waitFor(() => expect(graph.forget).toHaveBeenCalledWith('/graphs/work'))
  })

  it('requires typing the graph name before deleting the graph', async () => {
    graph.current = { root: '/graphs/work', name: 'Work', generation: 1 }
    await renderScreen('Vault')

    const section = page.getByRole('region', { name: 'Danger zone' })
    await section.getByRole('button', { name: /delete vault/i }).click()

    const dialog = page.getByRole('dialog', { name: /delete vault/i })
    await expect.element(dialog.getByText('/graphs/work')).toBeInTheDocument()
    // Deleting an adopted vault trashes the user's own folder — the dialog
    // must say so in as many words.
    await expect.element(dialog.getByText(/everything inside it to Trash/)).toBeInTheDocument()
    const confirm = dialog.getByRole('button', { name: /delete vault/i })
    await expect.element(confirm).toBeDisabled()

    const nameInput = dialog.getByLabelText('Vault name')
    await nameInput.fill('Wor')
    await expect.element(confirm).toBeDisabled()
    // Enter with a mismatched name must not delete either.
    await userEvent.keyboard('{Enter}')
    expect(graph.deleteGraph).not.toHaveBeenCalled()

    await nameInput.fill('Work')
    await expect.element(confirm).not.toBeDisabled()
    await confirm.click()

    await vi.waitFor(() => expect(graph.deleteGraph).toHaveBeenCalledTimes(1))
  })

  it('reflects the persisted markdown syntax mode', async () => {
    stored = { editorMarkdownSyntax: 'show' }
    await renderScreen('Writing')
    await expect.element(radio(/^show/i)).toBeChecked()
    await expect.element(radio(/^hide/i)).not.toBeChecked()
  })

  it('selecting Show applies instantly and persists', async () => {
    await renderScreen('Writing')
    await expect.element(radio(/^hide/i)).toBeChecked()

    await pickRadio(/^show/i)

    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, editorMarkdownSyntax: 'show' }]),
    )
    await expect.element(radio(/^show/i)).toBeChecked()
    await expect.element(radio(/^hide/i)).not.toBeChecked()
  })

  it('reflects the persisted text size', async () => {
    stored = { editorTextSize: 'large' }
    await renderScreen('Writing')
    await expect.element(radio(/^large/i)).toBeChecked()
    await expect.element(radio(/^medium/i)).not.toBeChecked()
  })

  it('selecting Large applies instantly and persists the text size', async () => {
    await renderScreen('Writing')
    await expect.element(radio(/^small/i)).toBeChecked()

    await pickRadio(/^large/i)

    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, editorTextSize: 'large' }]),
    )
    await expect.element(radio(/^large/i)).toBeChecked()
    await expect.element(radio(/^medium/i)).not.toBeChecked()
  })

  it('enables full-width notes instantly and persists the preference', async () => {
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', { name: /full-width notes/i })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')
    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ editorFullWidth: true }))
  })

  it('turns who-wrote-each-line shading on and persists it', async () => {
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', {
      name: /show who wrote each line/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')
    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ editorLineAuthors: true }))
  })

  it('reflects a persisted spell check opt-out', async () => {
    stored = { editorSpellCheck: false }
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', { name: /spell check/i })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
  })

  it('toggling spell check off applies instantly and persists', async () => {
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', { name: /spell check/i })
    // On by default.
    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, editorSpellCheck: false }]),
    )
  })

  it('reflects a persisted smooth caret animation opt-out', async () => {
    stored = { editorSmoothCaretAnimation: false }
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', {
      name: /smooth caret animation/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
  })

  it('disables smooth caret animation instantly and persists the preference', async () => {
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', {
      name: /smooth caret animation/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
    await vi.waitFor(() =>
      expect(saved.at(-1)).toMatchObject({ editorSmoothCaretAnimation: false }),
    )
  })

  it('disables Quick Entry and records a new global shortcut', async () => {
    await renderScreen('Writing')
    const quickEntry = page.getByRole('switch', { name: 'Quick Entry' })
    await expect.element(quickEntry).toHaveAttribute('aria-checked', 'true')

    await quickEntry.click()

    await expect.element(quickEntry).toHaveAttribute('aria-checked', 'false')
    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ quickCaptureEnabled: false }))

    const shortcut = page.getByRole('button', { name: 'Quick Entry shortcut' })
    await shortcut.click()
    await expect.element(shortcut).toHaveAttribute('aria-pressed', 'true')
    shortcut.element().dispatchEvent(
      new KeyboardEvent('keydown', {
        key: 'k',
        code: 'KeyK',
        metaKey: true,
        shiftKey: true,
        bubbles: true,
      }),
    )

    await expect.element(shortcut).toHaveAttribute('aria-pressed', 'false')
    await vi.waitFor(() =>
      expect(saved.at(-1)).toMatchObject({
        quickCaptureEnabled: false,
        quickCaptureShortcut: 'Mod-Shift-K',
      }),
    )
  })

  it('reflects a persisted default-bullet opt-out', async () => {
    stored = { editorDefaultBullet: false }
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', { name: /start with a bullet/i })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
  })

  it('toggling the default bullet off applies instantly and persists', async () => {
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', { name: /start with a bullet/i })
    // On by default.
    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, editorDefaultBullet: false }]),
    )
  })

  it('reflects a persisted bullet-after-heading opt-out', async () => {
    stored = { editorBulletAfterHeading: false }
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', {
      name: /bullet after a heading/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
  })

  it('toggling bullet-after-heading off persists independently of the seed bullet', async () => {
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', {
      name: /bullet after a heading/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, editorBulletAfterHeading: false }]),
    )
  })

  it('reflects the persisted theme and persists a new choice', async () => {
    stored = { theme: 'dark' }
    await renderScreen('Appearance')
    await expect.element(radio(/^dark/i)).toBeChecked()

    await pickRadio(/^light/i)

    await expect.element(radio(/^light/i)).toBeChecked()
    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS, theme: 'light' }]))
  })

  it('reflects the persisted date format', async () => {
    stored = { dateFormat: 'dmy' }
    await renderScreen('Writing')
    const trigger = page.getByRole('combobox', { name: 'Date format' })
    // The options label themselves with today's date in each order.
    await expect.element(trigger).toHaveTextContent(formatFullDate(new Date(), 'dmy'))
  })

  it('selecting day-month-year persists the date format', async () => {
    await renderScreen('Writing')
    const trigger = page.getByRole('combobox', { name: 'Date format' })
    await expect.element(trigger).toHaveTextContent(formatFullDate(new Date(), 'mdy'))

    await trigger.click()
    await page.getByRole('option', { name: formatFullDate(new Date(), 'dmy') }).click()

    await expect.element(trigger).toHaveTextContent(formatFullDate(new Date(), 'dmy'))
    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS, dateFormat: 'dmy' }]))
  })

  it('selecting ISO persists the date format', async () => {
    const now = new Date(2026, 5, 10, 12, 0, 0)
    vi.useFakeTimers({ shouldAdvanceTime: true })
    vi.setSystemTime(now)

    await renderScreen('Writing')
    const trigger = page.getByRole('combobox', { name: 'Date format' })
    const isoLabel = formatFullDate(now, 'iso')
    await expect.element(trigger).toHaveTextContent(formatFullDate(now, 'mdy'))

    await trigger.click()
    await page.getByRole('option', { name: isoLabel }).click()

    await expect.element(trigger).toHaveTextContent(isoLabel)
    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS, dateFormat: 'iso' }]))
  })

  it('shows the week start setting in Date & time', async () => {
    await renderScreen('Writing')
    const dateTime = page.getByRole('region', { name: 'Date & time' })

    await expect
      .element(dateTime.getByRole('combobox', { name: 'Start week on' }))
      .toBeInTheDocument()
  })

  it('selecting Sunday persists the week start day', async () => {
    await renderScreen('Writing')
    const trigger = page.getByRole('combobox', { name: 'Start week on' })
    await expect.element(trigger).toHaveTextContent('Monday')

    await trigger.click()
    await page.getByRole('option', { name: 'Sunday' }).click()

    await expect.element(trigger).toHaveTextContent('Sunday')
    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS, weekStartDay: 'sunday' }]))
  })

  it('selecting Saturday persists the week start day', async () => {
    await renderScreen('Writing')
    const trigger = page.getByRole('combobox', { name: 'Start week on' })
    await trigger.click()
    await page.getByRole('option', { name: 'Saturday' }).click()

    await expect.element(trigger).toHaveTextContent('Saturday')
    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ weekStartDay: 'saturday' }))
  })

  it('reflects the persisted time format', async () => {
    stored = { timeFormat: '24h' }
    await renderScreen('Writing')
    const trigger = page.getByRole('combobox', { name: 'Time format' })
    await expect.element(trigger).toHaveTextContent('24-hour')
  })

  it('selecting 24-hour persists the time format', async () => {
    await renderScreen('Writing')
    const trigger = page.getByRole('combobox', { name: 'Time format' })
    await expect.element(trigger).toHaveTextContent('12-hour')

    await trigger.click()
    await page.getByRole('option', { name: '24-hour' }).click()

    await expect.element(trigger).toHaveTextContent('24-hour')
    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS, timeFormat: '24h' }]))
  })

  it('reflects the persisted browser search engine', async () => {
    stored = { browserSearchEngine: 'google' }
    await renderScreen('Writing')
    await expect.element(radio(/^google/i)).toBeChecked()
    await expect.element(radio(/^duckduckgo/i)).not.toBeChecked()
  })

  it('selecting Google persists the browser search engine', async () => {
    await renderScreen('Writing')
    await expect.element(radio(/^duckduckgo/i)).toBeChecked()

    await pickRadio(/^google/i)

    await expect.element(radio(/^google/i)).toBeChecked()
    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ browserSearchEngine: 'google' }))
  })

  it('reflects a persisted opt-out of in-app browser links', async () => {
    stored = { browserOpenLinksInApp: false }
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', {
      name: /open links in the in-app browser/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
  })

  it('toggling in-app browser links off persists the preference', async () => {
    await renderScreen('Writing')
    const toggle = page.getByRole('switch', {
      name: /open links in the in-app browser/i,
    })
    await expect.element(toggle).toHaveAttribute('aria-checked', 'true')

    await toggle.click()

    await expect.element(toggle).toHaveAttribute('aria-checked', 'false')
    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ browserOpenLinksInApp: false }))
  })

  it('adds an All Notes filter tag, normalized, and persists it', async () => {
    await renderScreen('Writing')
    const input = page.getByLabelText('Add filter type')

    await input.fill(' #Meeting ')
    await page.getByRole('button', { name: 'Add', exact: true }).click()

    await expect.element(page.getByText('#meeting')).toBeInTheDocument()
    await vi.waitFor(() =>
      expect(saved).toEqual([
        {
          ...DEFAULT_SETTINGS,
          allNotesFilterTags: ['book', 'link', 'person', 'meeting'],
        },
      ]),
    )
  })

  it('rejects a tag name outside the #tag grammar with an inline error', async () => {
    await renderScreen('Writing')
    const input = page.getByLabelText('Add filter type')

    await input.fill('my tag')
    await page.getByRole('button', { name: 'Add', exact: true }).click()

    await expect.element(page.getByRole('alert')).toHaveTextContent(`"my tag" can't be a type`)
    // The draft stays put for fixing, and nothing reaches the store.
    await expect.element(input).toHaveValue('my tag')
    await vi.waitFor(() => expect(saved).toEqual([]))
  })

  it('ignores adding a duplicate filter tag', async () => {
    stored = { allNotesFilterTags: ['book'] }
    await renderScreen('Writing')
    // Defaults render before the disk document lands — wait for hydration
    // (the stored list has no `person`) so the click edits the loaded list.
    await expectLocatorToHaveCount(page.getByText('#person'), 0)
    await expect.element(page.getByText('#book')).toBeInTheDocument()

    await page.getByLabelText('Add filter type').fill('BOOK')
    await page.getByRole('button', { name: 'Add', exact: true }).click()

    await vi.waitFor(() => expect(saved).toEqual([]))
  })

  it('removes a filter tag and persists the rest', async () => {
    stored = { allNotesFilterTags: ['book', 'person'] }
    await renderScreen('Writing')
    // Wait for hydration (the stored list has no `link`), not just defaults.
    await expectLocatorToHaveCount(page.getByText('#link'), 0)
    await expect.element(page.getByText('#book')).toBeInTheDocument()

    await page.getByRole('button', { name: 'Remove book' }).click()

    expect(page.getByText('#book').query()).toBeNull()
    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, allNotesFilterTags: ['person'] }]),
    )
  })

  it('enabling semantic search persists the opt-in', async () => {
    await renderScreen('Vault')
    const enable = page.getByRole('button', {
      name: /enable semantic search/i,
    })

    await enable.click()

    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, semanticSearchEnabled: true }]),
    )
    // The control flips to the loading state (EmbeddingsSync owns the actual
    // download; the runtime here still reports `uninitialized`).
    await expect
      .element(page.getByRole('progressbar', { name: /model download/i }))
      .toBeInTheDocument()
  })

  it('shows byte-level progress while the model downloads', async () => {
    stored = { semanticSearchEnabled: true }
    embedStatus = {
      status: 'loading',
      progress: { downloaded: 45_000_000, total: 90_000_000 },
    }
    await renderScreen('Vault')

    const bar = page.getByRole('progressbar', { name: /model download/i })
    await expect.element(bar).toHaveAttribute('aria-valuenow', '50')
    await expect
      .element(page.getByText('Downloading the model — 45 MB of 90 MB'))
      .toBeInTheDocument()
  })

  it('shows the downloaded model once ready and persists a disable', async () => {
    stored = { semanticSearchEnabled: true }
    embedStatus = { status: 'ready', model: 'all-MiniLM-L6-v2' }
    await renderScreen('Vault')

    await expect
      .element(page.getByText(/model downloaded \(all-MiniLM-L6-v2\)/i))
      .toBeInTheDocument()

    await page.getByRole('button', { name: /disable/i }).click()

    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS }]))
    await expect
      .element(page.getByRole('button', { name: /enable semantic search/i }))
      .toBeInTheDocument()
    // Disabling is immediate — every semantic consumer gates on the setting,
    // so there is no "takes effect on the next launch" caveat to show even
    // while the runtime still reports `ready`.
    expect(page.getByText(/next launch/i).query()).toBeNull()
  })

  it('re-enabling after a failed load retries the download', async () => {
    embedStatus = { status: 'failed', message: 'offline' }
    await renderScreen('Vault')
    const enable = page.getByRole('button', {
      name: /enable semantic search/i,
    })

    await enable.click()

    // The opt-in persists AND the broken runtime gets a fresh embed_ensure —
    // EmbeddingsSync only loads `uninitialized` runtimes, so the explicit
    // action carries the retry.
    await vi.waitFor(() => expect(invoked).toContain('embed_ensure'))
    await vi.waitFor(() =>
      expect(saved).toEqual([{ ...DEFAULT_SETTINGS, semanticSearchEnabled: true }]),
    )
  })

  it('surfaces a failed load with retry and disable affordances', async () => {
    stored = { semanticSearchEnabled: true }
    embedStatus = { status: 'failed', message: 'no disk space' }
    await renderScreen('Vault')

    await expect.element(page.getByRole('alert')).toBeInTheDocument()
    await expect.element(page.getByText(/no disk space/i)).toBeInTheDocument()
    await expect.element(page.getByRole('button', { name: /try again/i })).toBeInTheDocument()

    // Backing out after a failure must work too — the opt-in isn't a trap.
    await page.getByRole('button', { name: /disable/i }).click()

    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS }]))
    await expect
      .element(page.getByRole('button', { name: /enable semantic search/i }))
      .toBeInTheDocument()
  })

  it('rebuilding the index wipes and re-applies the projection through the bridge', async () => {
    try {
      await renderScreen('Vault')

      await page.getByRole('button', { name: /rebuild index/i }).click()

      // The whole chain: button → rebuildIndexVisibly → wipe, then the
      // projection-version stamp that marks a completed rebuild. (The graph is
      // empty here, so there is no apply batch in between.)
      await vi.waitFor(() => expect(invoked).toContain('index_clear'))
      await vi.waitFor(() => expect(invoked).toContain('index_meta_set'))
    } finally {
      resetOperations()
    }
  })

  it('disables the index rebuild until a graph index is open', async () => {
    graph.indexGeneration = null
    await renderScreen('Vault')
    const button = page.getByRole('button', { name: /rebuild index/i })
    await expect.element(button).toBeDisabled()
  })

  it('opens the global shortcuts dialog from the editor settings row', async () => {
    await renderScreen('Writing')
    const section = page.getByRole('region', { name: 'Editor' })

    await section.getByRole('button', { name: /show all/i }).click()

    const dialog = page.getByRole('dialog', { name: 'Keyboard shortcuts' })
    // App scope (command titles) and editor scope (binding descriptions) still
    // come from the global cheat-sheet, not from a duplicated settings list.
    await expect.element(dialog.getByText('Toggle sidebar')).toBeInTheDocument()
    await expect.element(dialog.getByText('Go to today')).toBeInTheDocument()
    await expect.element(dialog.getByText('Bold')).toBeInTheDocument()
    await expect.element(dialog.getByText('Heading 1')).toBeInTheDocument()
    await expect.element(dialog.getByText('Open the AI menu on the selection')).toBeInTheDocument()
  })

  it('reflects and persists the AI chat system prompt', async () => {
    stored = { chatSystemPrompt: 'Answer as a careful research partner.' }
    await renderScreen('AI in Kore')
    const textarea = page.getByRole('textbox', { name: 'Instructions' })
    await expect.element(textarea).toHaveValue('Answer as a careful research partner.')

    await textarea.fill('  Challenge my assumptions.\nKeep the recommendation short.  ')
    await userEvent.tab()

    await vi.waitFor(() =>
      expect(saved.at(-1)).toMatchObject({
        chatSystemPrompt: 'Challenge my assumptions.\nKeep the recommendation short.',
      }),
    )
  })

  it('restores the default AI chat prompt', async () => {
    stored = { chatSystemPrompt: 'Always answer in haiku.' }
    await renderScreen('AI in Kore')
    const section = page.getByRole('region', { name: 'How it works' })
    await expect.element(section.getByRole('textbox')).toHaveValue('Always answer in haiku.')

    await section.getByRole('button', { name: 'Use default' }).click()

    await vi.waitFor(() => expect(saved.at(-1)).toMatchObject({ chatSystemPrompt: '' }))
  })

  it('keeps long AI prompts scrollable within the viewport', async () => {
    await renderScreen('AI in Kore')
    const section = page.getByRole('region', { name: 'Prompts', exact: true })

    await section.getByRole('button', { name: /add prompt/i }).click()
    const dialog = page.getByRole('dialog', { name: /add prompt/i })
    const promptBody = dialog.getByPlaceholder(/Translate the following/)

    expect(dialog.element().className).toContain('max-h-[calc(100dvh-2rem)]')
    expect(dialog.element().className).toContain('overflow-y-auto')
    expect(promptBody.element().className).toContain('field-sizing-fixed')
    expect(promptBody.element().className).toContain('max-h-[50dvh]')
    expect(promptBody.element().className).toContain('resize-y')
    expect(promptBody.element().className).toContain('overflow-y-auto')
  })

  it('adding an AI prompt persists the full document', async () => {
    await renderScreen('AI in Kore')
    const section = page.getByRole('region', { name: 'Prompts', exact: true })

    await section.getByRole('button', { name: /add prompt/i }).click()
    const dialog = page.getByRole('dialog', { name: /add prompt/i })
    await dialog.getByPlaceholder('Translate to French').fill('Translate to French')
    await dialog
      .getByPlaceholder(/Translate the following/)
      .fill('Translate to French.\n\n{{selectedText}}')
    await dialog.getByRole('button', { name: /add prompt/i }).click()

    await vi.waitFor(() =>
      expect(saved).toEqual([
        {
          ...DEFAULT_SETTINGS,
          aiPrompts: [
            {
              id: expect.any(String),
              label: 'Translate to French',
              body: 'Translate to French.\n\n{{selectedText}}',
              mode: 'replace',
            },
          ],
        },
      ]),
    )
    await expect
      .element(section.getByText('Translate to French', { exact: true }))
      .toBeInTheDocument()
  })

  it('removing a saved AI prompt persists the emptied list', async () => {
    stored = {
      aiPrompts: [
        {
          id: 'p1',
          label: 'Translate to French',
          body: '{{selectedText}}',
          mode: 'replace',
        },
      ],
    }
    await renderScreen('AI in Kore')
    const section = page.getByRole('region', { name: 'Prompts', exact: true })
    const remove = section.getByRole('button', {
      name: /remove translate to french/i,
    })

    await remove.click()

    await vi.waitFor(() => expect(saved).toEqual([{ ...DEFAULT_SETTINGS }]))
  })

  it('editing a saved AI prompt persists the change', async () => {
    stored = {
      aiPrompts: [
        {
          id: 'p1',
          label: 'Translate to French',
          body: '{{selectedText}}',
          mode: 'replace',
        },
      ],
    }
    await renderScreen('AI in Kore')
    const section = page.getByRole('region', { name: 'Prompts', exact: true })
    const edit = section.getByRole('button', {
      name: /edit translate to french/i,
    })

    await edit.click()
    const dialog = page.getByRole('dialog', { name: /edit prompt/i })
    await dialog.getByPlaceholder('Translate to French').fill('Translate to German')
    await dialog.getByRole('button', { name: /^save$/i }).click()

    await vi.waitFor(() =>
      expect(saved).toEqual([
        {
          ...DEFAULT_SETTINGS,
          aiPrompts: [
            {
              id: 'p1',
              label: 'Translate to German',
              body: '{{selectedText}}',
              mode: 'replace',
            },
          ],
        },
      ]),
    )
  })
})

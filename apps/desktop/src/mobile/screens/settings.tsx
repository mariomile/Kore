import { useId, useState, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import {
  aiProvider,
  aiProviderRequiresApiKey,
  listNotes,
  syncSummary,
  normalizeChatSystemPrompt,
  configuredTranscriptionProviders,
  transcriptionModelFor,
  TRANSCRIPTION_LANGUAGE_OPTIONS,
  TRANSCRIPTION_MODEL_OPTIONS,
  type AiPrompt,
  type AiProviderConfig,
  type TranscriptionProvider,
} from '@kore/core'
import { useAiPrompts } from '@/hooks/use-ai-prompts'
import { useAiProviders } from '@/hooks/use-ai-providers'
import { useAppVersion } from '@/hooks/use-app-version'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { marketingVersion } from '@/lib/marketing-version'
import { openUrlSync } from '@/lib/open-url'
import { isNativeShell } from '@/lib/platform'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { AddAiProviderDrawer } from '@/mobile/add-ai-provider-drawer'
import { AiPromptDrawer } from '@/mobile/ai-prompt-drawer'
import { AiProviderActionsDrawer } from '@/mobile/ai-provider-actions-drawer'
import { ChatSystemPromptDrawer } from '@/mobile/chat-system-prompt-drawer'
import { MobileConnectorsGroup } from '@/mobile/connectors-group'
import { MobileGithubSyncGroup } from '@/mobile/settings-github-sync-group'
import { MobileAgentsGroup } from '@/mobile/settings-agents-group'
import { MOBILE_GITHUB_SYNC_ANCHOR, MobileSyncOverview } from '@/mobile/settings-sync-overview'
import { useGithubSyncSummary } from '@/mobile/use-github-sync-summary'
import { PRIVACY_POLICY_URL } from '@/mobile/legal-urls'
import { MobileCalendarSettings } from '@/mobile/mobile-calendar-settings'
import { MobileScreenHeader } from '@/mobile/screen-header'
import { SearchInput } from '@/mobile/search-input'
import { showsMobileSettingsSection } from '@/mobile/settings-search'
import { MobileSettingsHome } from '@/mobile/settings-home'
import { useBarHeightVar } from '@/mobile/use-bar-height'
import { MobileAppearanceGroup } from '@/mobile/settings-appearance-group'
import { MobileDailyNotesGroup } from '@/mobile/settings-daily-notes-group'
import { MobileSearchGroup } from '@/mobile/settings-search-group'
import {
  SettingsActionRow,
  SettingsChipsRow,
  SettingsGroup,
  SettingsNavRow,
  SettingsSwitchRow,
  SettingsValueRow,
} from '@/mobile/settings-list'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { useSyncState } from '@/providers/sync-controls'
import { settingsRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { SETTINGS_GROUPS, type SettingsGroupId } from '@/components/settings/sections'
import { settingsGroupHero } from '@/components/settings/ai-direction-hero'
import { useOpenAboutYou } from '@/components/agents/agent-knowledge-section'
import { openWhatsNew } from '@/components/whats-new/whats-new-store'

function aiProviderValue(provider: AiProviderConfig, defaultProviderId: string | null): string {
  const credential =
    aiProviderRequiresApiKey(provider.provider) || provider.keyHint !== ''
      ? `·····${provider.keyHint}`
      : 'No API key'
  return provider.id === defaultProviderId ? `${credential} · Default` : credential
}

/**
 * The mobile Settings screen — a pushed card (route kind `settings`) in the
 * iOS inset-grouped idiom, replacing the old bottom-sheet hodgepodge. The
 * graph row discloses into the Graphs switcher screen; appearance and editor
 * preferences edit the shared settings document (the same keys desktop
 * exposes); the GitHub group ({@link MobileGithubSyncGroup}) owns connecting
 * and disconnecting sync for the local vault.
 */
/**
 * The transcription models this provider offers as chips. A model typed on
 * desktop is not in the curated list, so it rides along as its own chip —
 * otherwise the row would render nothing selected while that model is the
 * one actually transcribing.
 */
function transcriptionModelOptions(
  provider: TranscriptionProvider,
  current: string,
): { value: string; label: string }[] {
  const curated = TRANSCRIPTION_MODEL_OPTIONS[provider].map((model) => ({
    value: model.id,
    label: model.label,
  }))
  return curated.some((option) => option.value === current)
    ? curated
    : [...curated, { value: current, label: current }]
}

/** On-device transcription languages, keeping a stored value outside the list. */
function transcriptionLanguageOptions(current: string): { value: string; label: string }[] {
  const curated = [...TRANSCRIPTION_LANGUAGE_OPTIONS]
  return curated.some((option) => option.value === current)
    ? curated
    : [...curated, { value: current, label: current }]
}

export interface MobileSettingsProps {
  /** The page this card shows, or null for the list of pages. */
  group: SettingsGroupId | null
}

export function MobileSettings({ group }: MobileSettingsProps): ReactElement {
  const { back, canBack, navigate } = useRouter()
  const { scopeRef, barRef } = useBarHeightVar('--mobile-header-height')
  const { graph, mobileStorageKind, platform } = useGraph()
  const isIos = platform === 'ios'
  const { settings, updateSettings } = useSettings()
  const version = useAppVersion()
  const [settingsQuery, setSettingsQuery] = useState('')
  const { providers, defaultProvider, addProvider, removeProvider, makeDefault, setDefaultModel } =
    useAiProviders()
  const [addProviderOpen, setAddProviderOpen] = useState(false)
  const [systemPromptOpen, setSystemPromptOpen] = useState(false)
  const { prompts, addPrompt, updatePrompt, removePrompt } = useAiPrompts()
  // The edited prompt sticks around after close so the exit animation has
  // content; `promptOpen` alone drives visibility (the edit-sheet pattern).
  const [editingPrompt, setEditingPrompt] = useState<AiPrompt | 'new' | null>(null)
  const [promptOpen, setPromptOpen] = useState(false)
  const audioMemoDescriptionId = useId()
  const transcriptionProviders = configuredTranscriptionProviders({
    providers: settings.aiProviders,
    defaultProviderId: settings.defaultAiProviderId,
  })
  // The managed provider sticks around after close so the exit animation has
  // content; `manageOpen` alone drives visibility (the edit-sheet pattern).
  const [managedProvider, setManagedProvider] = useState<AiProviderConfig | null>(null)
  const [manageOpen, setManageOpen] = useState(false)

  const openAboutYou = useOpenAboutYou()
  const bridgeReady = useBridgeReady()
  const { data: notes } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'mobile-note-count'],
    queryFn: () => listNotes(),
    enabled: bridgeReady && graph !== null,
  })

  const github = useGithubSyncSummary()
  const sync = useSyncState()
  const { repo, status } = github

  const storageLabel =
    mobileStorageKind === 'icloud'
      ? 'iCloud Drive'
      : mobileStorageKind === 'local'
        ? 'This device'
        : undefined
  const showGraph = showsMobileSettingsSection('graph', group, settingsQuery, [graph?.name ?? ''])
  const showSearch = showsMobileSettingsSection('search', group, settingsQuery)
  const showAppearance = showsMobileSettingsSection('appearance', group, settingsQuery)
  const showAgents = showsMobileSettingsSection('agents', group, settingsQuery)
  const showMemory = showsMobileSettingsSection('memory', group, settingsQuery)
  const showCalendar = isIos && showsMobileSettingsSection('calendar', group, settingsQuery)
  const showEditor = showsMobileSettingsSection('editor', group, settingsQuery)
  const showAi = showsMobileSettingsSection(
    'ai',
    group,
    settingsQuery,
    providers.map((provider) => aiProvider(provider.provider).label),
  )
  const showPrompts = showsMobileSettingsSection(
    'prompts',
    group,
    settingsQuery,
    prompts.map((prompt) => prompt.label),
  )
  const showAudio = showsMobileSettingsSection(
    'audio',
    group,
    settingsQuery,
    transcriptionProviders.map((provider) => aiProvider(provider).label),
  )
  const showBackup =
    github.available &&
    showsMobileSettingsSection('backup', group, settingsQuery, [
      repo?.owner ?? '',
      repo?.name ?? '',
      status?.label ?? '',
    ])
  const showStatus = showsMobileSettingsSection('status', group, settingsQuery)
  const showConnectors = showsMobileSettingsSection('connectors', group, settingsQuery)
  const showAbout = showsMobileSettingsSection('about', group, settingsQuery, [version ?? ''])
  const hasMatches =
    showGraph ||
    showAgents ||
    showMemory ||
    showAppearance ||
    showCalendar ||
    showEditor ||
    showAi ||
    showPrompts ||
    showAudio ||
    showStatus ||
    showBackup ||
    showConnectors ||
    showAbout

  const page = group === null ? null : (SETTINGS_GROUPS.find((entry) => entry.id === group) ?? null)
  const searching = settingsQuery.trim() !== ''
  const pageValues: Partial<Record<SettingsGroupId, string | undefined>> = {
    sync: syncSummary(sync.primary, sync.status),
    ai: defaultProvider === null ? undefined : aiProvider(defaultProvider.provider).label,
    about: version === null ? undefined : marketingVersion(version),
  }

  return (
    <div ref={scopeRef} className="relative flex h-full w-screen flex-col">
      <MobileScreenHeader
        ref={barRef}
        title={page?.title ?? 'Settings'}
        onBack={() =>
          canBack ? back() : navigate(page === null ? { kind: 'today' } : settingsRoute())
        }
      />
      <main
        className="min-h-0 flex-1 overflow-y-auto"
        style={{
          paddingTop: 'var(--mobile-header-height, 0px)',
          paddingBottom: 'var(--mobile-tab-bar-height, env(safe-area-inset-bottom))',
        }}
      >
        <div className="flex flex-col gap-6 px-4 py-4">
          {page === null ? (
            <SearchInput
              aria-label="Search settings"
              placeholder="Search settings…"
              value={settingsQuery}
              onValueChange={setSettingsQuery}
            />
          ) : (
            <div className="-mb-2 flex flex-col gap-3 px-1">
              <p className="text-[15px] text-pretty text-text-secondary">{page.description}</p>
              {settingsGroupHero(page.id)}
            </div>
          )}

          {page === null && !searching ? (
            <MobileSettingsHome
              vaultName={graph?.name ?? null}
              vaultDetail={
                notes === undefined
                  ? storageLabel
                  : [`${notes.length} notes`, storageLabel].filter(Boolean).join(' · ')
              }
              onOpenVault={() => navigate(settingsRoute('vault'))}
              pageValues={pageValues}
              onOpenPage={(id) => navigate(settingsRoute(id))}
            />
          ) : null}

          {showGraph ? (
            <SettingsGroup footer="Tap to open another vault or make a new one.">
              <SettingsNavRow
                label={graph?.name ?? '—'}
                value={storageLabel}
                onPress={() => navigate({ kind: 'graphs' })}
              />
            </SettingsGroup>
          ) : null}

          {showSearch ? <MobileSearchGroup /> : null}

          {showAgents ? <MobileAgentsGroup /> : null}

          {showMemory ? (
            <SettingsGroup
              header="What they know about you"
              footer="Kept as notes in your vault. Your AIs read them and keep them current."
            >
              <SettingsNavRow label="About you" onPress={openAboutYou} />
              <SettingsNavRow label="Memory" onPress={() => navigate({ kind: 'memory' })} />
            </SettingsGroup>
          ) : null}

          {showAppearance ? <MobileAppearanceGroup /> : null}

          {showCalendar ? <MobileCalendarSettings /> : null}

          {showEditor ? (
            <SettingsGroup header="Editor">
              <SettingsSwitchRow
                label="Smooth caret animation"
                checked={settings.editorSmoothCaretAnimation}
                onCheckedChange={(editorSmoothCaretAnimation) =>
                  updateSettings({ editorSmoothCaretAnimation })
                }
              />
              <SettingsSwitchRow
                label="Start with a bullet"
                checked={settings.editorDefaultBullet}
                onCheckedChange={(editorDefaultBullet) => updateSettings({ editorDefaultBullet })}
              />
              <SettingsSwitchRow
                label="Bullet after a heading"
                checked={settings.editorBulletAfterHeading}
                onCheckedChange={(editorBulletAfterHeading) =>
                  updateSettings({ editorBulletAfterHeading })
                }
              />
            </SettingsGroup>
          ) : null}

          {showEditor ? <MobileDailyNotesGroup /> : null}

          {showAi ? (
            <SettingsGroup
              header="Who answers"
              footer="Keys stay in this device’s keychain and are never synced."
            >
              {providers.map((provider) => (
                <SettingsNavRow
                  key={provider.id}
                  label={aiProvider(provider.provider).label}
                  value={aiProviderValue(provider, defaultProvider?.id ?? null)}
                  onPress={() => {
                    setManagedProvider(provider)
                    setManageOpen(true)
                  }}
                />
              ))}
              <SettingsActionRow label="Add AI provider" onPress={() => setAddProviderOpen(true)} />
            </SettingsGroup>
          ) : null}

          {showAi ? (
            <SettingsGroup
              header="How it works"
              footer="The AI changes your notes directly, with an Undo in the chat. Private notes stay off limits."
            >
              <SettingsValueRow label="Changes notes for you" value="Always on" />
              <SettingsNavRow
                label="Instructions"
                value={
                  normalizeChatSystemPrompt(settings.chatSystemPrompt) === '' ? 'Default' : 'Custom'
                }
                onPress={() => setSystemPromptOpen(true)}
              />
            </SettingsGroup>
          ) : null}

          {showPrompts ? (
            <SettingsGroup
              header="Prompts"
              footer="Prompts run on text you select in a note, after the built-in set. They stay on this device and aren’t synced."
            >
              {prompts.map((prompt) => (
                <SettingsNavRow
                  key={prompt.id}
                  label={prompt.label}
                  onPress={() => {
                    setEditingPrompt(prompt)
                    setPromptOpen(true)
                  }}
                />
              ))}
              <SettingsActionRow
                label="Add prompt"
                onPress={() => {
                  setEditingPrompt('new')
                  setPromptOpen(true)
                }}
              />
            </SettingsGroup>
          ) : null}

          {showAudio ? (
            <SettingsGroup
              header="Voice memos"
              footer={
                transcriptionProviders.length === 0
                  ? 'Uses AI to add punctuation, paragraphs, and light Markdown once an AI provider is set. Without one, memos are transcribed on this iPhone and the audio never leaves it.'
                  : 'Uses AI to add punctuation, paragraphs, and light Markdown.'
              }
              footerId={audioMemoDescriptionId}
            >
              <SettingsSwitchRow
                label="Transcription auto-format"
                checked={settings.transcriptionFormat}
                descriptionId={audioMemoDescriptionId}
                onCheckedChange={(transcriptionFormat) => updateSettings({ transcriptionFormat })}
              />
              {isNativeShell() ? (
                <SettingsChipsRow
                  label="Spoken language"
                  value={settings.transcriptionLanguage}
                  options={transcriptionLanguageOptions(settings.transcriptionLanguage)}
                  onChange={(transcriptionLanguage) => updateSettings({ transcriptionLanguage })}
                />
              ) : null}
              {transcriptionProviders.map((provider) => (
                <SettingsChipsRow
                  key={provider}
                  label={`${aiProvider(provider).label} model`}
                  value={transcriptionModelFor(settings.transcriptionModels, provider)}
                  options={transcriptionModelOptions(
                    provider,
                    transcriptionModelFor(settings.transcriptionModels, provider),
                  )}
                  onChange={(model) => {
                    updateSettings({
                      transcriptionModels: {
                        ...settings.transcriptionModels,
                        [provider]: model,
                      },
                    })
                  }}
                />
              ))}
            </SettingsGroup>
          ) : null}

          {showStatus ? <MobileSyncOverview /> : null}

          {showBackup ? (
            <div id={MOBILE_GITHUB_SYNC_ANCHOR} className="scroll-mt-4">
              <MobileGithubSyncGroup />
            </div>
          ) : null}

          {showConnectors ? <MobileConnectorsGroup /> : null}

          {showAbout ? (
            <SettingsGroup header="About">
              <SettingsValueRow
                label="Notes"
                value={notes === undefined ? '…' : String(notes.length)}
              />
              <SettingsValueRow
                label="Version"
                value={version === null ? '…' : marketingVersion(version)}
              />
              <SettingsNavRow
                label="What’s new"
                onPress={() => {
                  openWhatsNew()
                }}
              />
              <SettingsActionRow
                label="Privacy Policy"
                onPress={() => {
                  openUrlSync(PRIVACY_POLICY_URL)
                }}
              />
            </SettingsGroup>
          ) : null}

          {searching && !hasMatches ? (
            <p className="py-10 text-center text-sm text-text-muted">No settings found</p>
          ) : null}
        </div>
      </main>
      <AddAiProviderDrawer
        open={addProviderOpen}
        onOpenChange={setAddProviderOpen}
        onAdd={addProvider}
      />
      <AiProviderActionsDrawer
        provider={managedProvider}
        isDefault={managedProvider !== null && managedProvider.id === defaultProvider?.id}
        open={manageOpen}
        onOpenChange={setManageOpen}
        onMakeDefault={makeDefault}
        onSetDefaultModel={setDefaultModel}
        onRemove={removeProvider}
      />
      <ChatSystemPromptDrawer
        value={settings.chatSystemPrompt}
        open={systemPromptOpen}
        onOpenChange={setSystemPromptOpen}
        onSave={(chatSystemPrompt) => updateSettings({ chatSystemPrompt })}
      />
      <AiPromptDrawer
        prompt={editingPrompt}
        open={promptOpen}
        onOpenChange={setPromptOpen}
        onSave={(draft) => {
          if (editingPrompt === 'new') {
            addPrompt(draft)
          } else if (editingPrompt !== null) {
            updatePrompt(editingPrompt.id, draft)
          }
        }}
        onRemove={removePrompt}
      />
    </div>
  )
}

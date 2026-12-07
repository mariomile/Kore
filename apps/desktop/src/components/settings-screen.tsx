import { useEffect, type ComponentType, type ReactElement } from 'react'
import { Close } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { settingsGroupOf, settingsRoute, type SettingsRouteGroup } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { useCloseSettings } from '@/routing/use-close-settings'
import { AgentKnowledgeSection } from './agents/agent-knowledge-section'
import { AiAutomationsSection } from './agents/ai-automations-section'
import { AiPersonalitiesSection } from './agents/ai-personalities-section'
import { AboutSection } from './settings/about-section'
import { AgentsAdvancedSection } from './settings/agents-advanced-section'
import { AgentsSection } from './settings/agents-section'
import { AiChatSection } from './settings/ai-chat-section'
import { settingsGroupHero } from './settings/ai-direction-hero'
import { AiPromptsSection } from './settings/ai-prompts-section'
import { AiProvidersSection } from './settings/ai-providers-section'
import { AllNotesSection } from './settings/all-notes-section'
import { AppearanceSection } from './settings/appearance-section'
import { AudioMemosSection } from './settings/audio-memos-section'
import { BrowserSection } from './settings/browser-section'
import { ConnectorSection } from './settings/connector-section'
import { DateTimeSection } from './settings/date-time-section'
import { DestructiveSection } from './settings/destructive-section'
import { EditorSection } from './settings/editor-section'
import { IntegrationsPage } from './settings/integrations-page'
import { IntegrationsSection } from './settings/integrations-section'
import { SyncOverviewSection } from './settings/sync-overview-section'
import { KoreCloudSection } from './settings/kore-cloud-section'
import { McpSection } from './settings/mcp-section'
import { PastedResourcesSection } from './settings/pasted-resources-section'
import { ObsidianImportSection } from './settings/obsidian-import-section'
import { SearchSection } from './settings/search-section'
import { DailyNotesSection } from './settings/daily-notes-section'
import type { SettingsSectionEntry, SettingsSectionId } from './settings/sections'
import { SettingsNavigator } from './settings/settings-navigator'
import { SyncSection } from './settings/sync-section'
import { TasksSection } from './settings/tasks-section'
import { TemplatesSection } from './settings/templates-section'
import { VaultCompatSection } from './settings/vault-compat-section'
import {
  useVisibleSettingsGroups,
  type VisibleSettingsGroup,
} from './settings/use-visible-settings-sections'

const SECTION_COMPONENTS: Record<SettingsSectionId, ComponentType> = {
  appearance: AppearanceSection,
  editor: EditorSection,
  'date-time': DateTimeSection,
  'daily-notes': DailyNotesSection,
  browser: BrowserSection,
  templates: TemplatesSection,
  'all-notes': AllNotesSection,
  tasks: TasksSection,
  'pasted-resources': PastedResourcesSection,
  search: SearchSection,
  'ai-providers': AiProvidersSection,
  'ai-chat': AiChatSection,
  'ai-prompts': AiPromptsSection,
  'audio-memos': AudioMemosSection,
  mcp: McpSection,
  'ai-personalities': AiPersonalitiesSection,
  'ai-automations': AiAutomationsSection,
  'agent-knowledge': AgentKnowledgeSection,
  agents: AgentsSection,
  'agents-advanced': AgentsAdvancedSection,
  'sync-overview': SyncOverviewSection,
  'kore-cloud': KoreCloudSection,
  sync: SyncSection,
  granola: () => <ConnectorSection id="granola" />,
  readwise: () => <ConnectorSection id="readwise" />,
  apple: IntegrationsSection,
  'vault-compat': VaultCompatSection,
  'obsidian-import': ObsidianImportSection,
  about: AboutSection,
  destructive: DestructiveSection,
}

/**
 * Groups drawn as a page of their own rather than a stack of section cards:
 * Integrations is an overview of tiles that opens one source at a time.
 */
const GROUP_PAGES: Partial<
  Record<SettingsRouteGroup, ComponentType<{ sections: readonly SettingsSectionEntry[] }>>
> = {
  integrations: IntegrationsPage,
}

/**
 * The settings screen: a stable local sidebar selects one settings group at a
 * time, and the page pane scrolls independently. On the Mac it fills the
 * Settings modal sheet (`settings-modal.tsx`); it is not a strip tab, and Close (or Escape)
 * returns to the previous route. Every control still applies instantly
 * through the settings provider.
 */
export function SettingsScreen({
  closeOnEscape = true,
}: {
  /** Off inside the modal, whose dialog already closes on Escape. */
  closeOnEscape?: boolean
}): ReactElement {
  const groups = useVisibleSettingsGroups()
  const { navigate, route } = useRouter()
  const requestedGroup = settingsGroupOf(route)
  const activeGroup = groups.find((group) => group.id === requestedGroup) ?? groups[0]
  const activeGroupId = activeGroup?.id ?? 'sync'
  const closeSettings = useCloseSettings()
  const hero = activeGroup === undefined ? null : settingsGroupHero(activeGroup.id)

  useEffect(() => {
    if (!closeOnEscape) {
      return
    }
    function onKeyDown(event: KeyboardEvent): void {
      if (event.key !== 'Escape' || event.defaultPrevented) {
        return
      }
      event.preventDefault()
      closeSettings()
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [closeOnEscape, closeSettings])

  return (
    <div aria-label="Settings" className="flex h-full min-h-0 overflow-hidden bg-surface-app">
      <aside className="w-56 shrink-0 bg-surface-sunken px-3 py-5">
        <div className="flex items-center justify-between gap-2 pl-2.5">
          <h1 className="text-[15px] font-semibold text-text">Settings</h1>
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            aria-label="Close settings"
            onClick={closeSettings}
            className="text-text-muted hover:text-text-secondary"
          >
            <Close aria-hidden className="size-3.5" />
          </Button>
        </div>
        <SettingsNavigator
          groups={groups}
          activeGroupId={activeGroupId}
          onSelectGroup={(id) => navigate(settingsRoute(id))}
          className="mt-5"
        />
      </aside>

      <main className="min-w-0 flex-1 overflow-y-auto bg-surface" aria-live="polite">
        {activeGroup === undefined ? null : (
          <div className="mx-auto w-full max-w-3xl px-8 py-9 lg:px-12">
            <header className="mb-8">
              <h2 className="text-xl font-semibold tracking-tight text-text">
                {activeGroup.title}
              </h2>
              <p className="mt-1.5 max-w-xl text-sm text-pretty text-text-secondary">
                {activeGroup.description}
              </p>
              {hero === null ? null : <div className="mt-4">{hero}</div>}
            </header>
            <GroupBody key={activeGroup.id} group={activeGroup} />
          </div>
        )}
      </main>
    </div>
  )
}

/** A group's content: its own page when it has one, else its section cards. */
function GroupBody({ group }: { group: VisibleSettingsGroup }): ReactElement {
  const Page = GROUP_PAGES[group.id]
  if (Page !== undefined) {
    return <Page sections={group.sections} />
  }
  return (
    <div>
      {group.sections.map((section) => {
        const Section = SECTION_COMPONENTS[section.id]
        return <Section key={section.id} />
      })}
    </div>
  )
}

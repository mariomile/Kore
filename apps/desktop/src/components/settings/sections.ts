import { APP_NAME } from '@/lib/app-name'
import type { SettingsRouteGroup } from '@/routing/route'

/**
 * The canonical registry of settings page sections, organized in groups.
 * The section cards, the group headers, and the sticky navigator all render
 * from this one structure, so page order, group labels, and jump targets can
 * never drift apart. Group ids must stay aligned with {@link SettingsRouteGroup}.
 */
export const SETTINGS_GROUPS = [
  {
    id: 'sync',
    title: 'Sync',
    description:
      'Keep your notes the same on every device, and get them back if something goes wrong.',
    sections: [
      // The state at a glance, the "Sync with" choice, devices and space.
      { id: 'sync-overview', title: 'Status' },
      // Kore Cloud: instant sync between devices, reachable by agents.
      { id: 'kore-cloud', title: 'Kore Cloud' },
      // GitHub sync, iCloud Drive and the scheduled backup.
      { id: 'sync', title: 'GitHub and iCloud' },
    ],
  },
  {
    id: 'ai',
    title: 'AI in Kore',
    description:
      'The AI that answers you inside Kore. It changes your notes for you, always one Undo away.',
    sections: [
      { id: 'ai-providers', title: 'Who answers' },
      // The custom instructions, under the always-on note editing line.
      { id: 'ai-chat', title: 'How it works' },
      { id: 'ai-prompts', title: 'Prompts' },
      // Tools Kore's own chat can call — not how other AIs reach the vault.
      { id: 'mcp', title: 'Tools' },
      // Soul + memory profiles under agents/: who the AI is in a chat.
      { id: 'ai-personalities', title: 'Personalities' },
      { id: 'ai-automations', title: 'Automations' },
      { id: 'audio-memos', title: 'Voice memos' },
    ],
  },
  {
    id: 'agents',
    title: 'Connect Agents',
    description:
      'Give your agents your Kore memory. Notes marked private never leave your devices.',
    sections: [
      // macOS only: the Kore link on top, then one list of agents with their status.
      { id: 'agents', title: 'Agents' },
      // The About you profile and the shared memory every AI reads and keeps.
      { id: 'agent-knowledge', title: 'What they know about you' },
      // macOS only, folded by default — skills, MCP config, remote access, repo.
      { id: 'agents-advanced', title: 'Advanced' },
    ],
  },
  {
    // Everything that brings outside context into the vault, on a page of
    // its own: one card per source (where notes land, what they hold, when
    // they sync) and the Apple frameworks.
    id: 'integrations',
    title: 'Connected apps',
    description: 'Bring meetings, highlights and your calendar into your notes.',
    sections: [
      { id: 'granola', title: 'Granola' },
      { id: 'readwise', title: 'Readwise' },
      // Only shown where the OS frameworks exist — see use-visible-settings-sections.
      { id: 'apple', title: 'Calendar & contacts' },
    ],
  },
  {
    id: 'appearance',
    title: 'Appearance',
    description: 'Theme, color, font and how dense Kore feels.',
    sections: [{ id: 'appearance', title: 'Appearance' }],
  },
  {
    id: 'writing',
    title: 'Writing',
    description: 'How the editor behaves, and what Kore does with what you paste and plan.',
    sections: [
      { id: 'editor', title: 'Editor' },
      { id: 'date-time', title: 'Date & time' },
      { id: 'daily-notes', title: 'Daily notes' },
      { id: 'templates', title: 'Note templates' },
      { id: 'tasks', title: 'Tasks' },
      // The look a pasted web address takes, by site (YouTube, X, other).
      { id: 'links', title: 'Links' },
      // Whether a paste also files a resource card in Links / Images / PDFs / Files.
      { id: 'pasted-resources', title: 'Pasted links & files' },
      { id: 'browser', title: 'Browser' },
    ],
  },
  {
    id: 'vault',
    title: 'Vault',
    description: 'The folder your notes live in, and how Kore reads it.',
    sections: [
      { id: 'search', title: 'Search' },
      // Only shown for vaults with Obsidian settings — see use-visible-settings-sections.
      { id: 'vault-compat', title: 'Obsidian compatibility' },
      // Same visibility rule: a dry run of converting the vault to Kore's layout.
      { id: 'obsidian-import', title: 'Convert to Kore layout' },
      { id: 'destructive', title: 'Danger zone' },
    ],
  },
  {
    id: 'about',
    title: `About ${APP_NAME}`,
    description: 'Version, updates and privacy.',
    sections: [{ id: 'about', title: 'About' }],
  },
] as const satisfies readonly {
  readonly id: SettingsRouteGroup
  readonly title: string
  /** One plain sentence under the page title: what the page is for. */
  readonly description: string
  readonly sections: readonly { readonly id: string; readonly title: string }[]
}[]

/** One settings group (a page segment with a label over its section cards). */
export type SettingsGroup = (typeof SETTINGS_GROUPS)[number]

/** Identifier of one {@link SETTINGS_GROUPS} entry. */
export type SettingsGroupId = SettingsGroup['id']

/** Identifier of one {@link SETTINGS_SECTIONS} entry. */
export type SettingsSectionId = (typeof SETTINGS_GROUPS)[number]['sections'][number]['id']

/** One registered settings section. */
export interface SettingsSectionEntry {
  id: SettingsSectionId
  title: string
}

/** The flat, ordered section list — derived, so it always matches the groups. */
export const SETTINGS_SECTIONS: readonly SettingsSectionEntry[] = SETTINGS_GROUPS.flatMap(
  (group) => group.sections as readonly SettingsSectionEntry[],
)

/** The heading a section renders — shared by its card and the navigator. */
export function settingsSectionTitle(id: SettingsSectionId): string {
  return SETTINGS_SECTIONS.find((section) => section.id === id)?.title ?? id
}

/** The DOM id a section card carries (prefixed to keep document ids unique). */
export function settingsSectionDomId(id: SettingsSectionId): string {
  return `settings-${id}`
}

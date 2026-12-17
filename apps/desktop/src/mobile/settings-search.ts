import type { SettingsGroupId } from '@/components/settings/sections'

const SETTINGS_SEARCH_TERMS = {
  status: 'sync status devices iphone space storage kore cloud github icloud',
  graph: 'vault graph storage device icloud this device switch',
  search: 'search semantic meaning model download embeddings wi-fi cellular',
  agents: 'connect agents other ais claude chatgpt grok connect connector mcp add kore',
  memory: 'what they know about you memory remember episodes profile',
  appearance:
    'appearance theme system light ash paper dark graphite ink space midnight accent color red orange yellow green teal blue purple pink text size small medium large font sans serif mono spacing compact relaxed corners default round haptic feedback haptics vibration',
  calendar: 'calendar events access open settings',
  editor: 'editor smooth caret animation start bullet bullet after heading typography writing',
  links:
    'links pasted paste youtube videos x posts twitter other links mention card preview plain look',
  ai: 'ai in kore who answers provider model how it works instructions system prompt changes notes edit undo api key',
  prompts: 'prompts ai prompts custom prompt add prompt',
  audio: 'voice memos audio memo transcription auto format model',
  backup: 'sync backup github',
  connectors: 'integrations connectors readwise granola highlights meetings import sync daily',
  about: 'about notes version privacy policy',
} as const

export type MobileSettingsSection = keyof typeof SETTINGS_SEARCH_TERMS

/** Whether a Settings section matches the query and its current dynamic labels. */
export function matchesMobileSettingsSection(
  query: string,
  section: MobileSettingsSection,
  dynamicLabels: readonly string[] = [],
): boolean {
  const needle = query.trim().toLowerCase()
  if (needle === '') {
    return true
  }
  return `${SETTINGS_SEARCH_TERMS[section]} ${dynamicLabels.join(' ')}`
    .toLowerCase()
    .includes(needle)
}

/** The Settings page each mobile section lives on (the Mac pages, same names). */
export const MOBILE_SECTION_PAGE: Record<MobileSettingsSection, SettingsGroupId> = {
  status: 'sync',
  backup: 'sync',
  agents: 'agents',
  memory: 'agents',
  connectors: 'integrations',
  calendar: 'integrations',
  ai: 'ai',
  prompts: 'ai',
  audio: 'ai',
  appearance: 'appearance',
  editor: 'writing',
  links: 'writing',
  graph: 'vault',
  search: 'vault',
  about: 'about',
}

/**
 * Whether a section shows: while searching, every page's sections that match;
 * otherwise only the open page's own. The list itself (no page) shows none.
 */
export function showsMobileSettingsSection(
  section: MobileSettingsSection,
  page: SettingsGroupId | null,
  query: string,
  dynamicLabels: readonly string[] = [],
): boolean {
  if (query.trim() !== '') {
    return matchesMobileSettingsSection(query, section, dynamicLabels)
  }
  return page !== null && MOBILE_SECTION_PAGE[section] === page
}

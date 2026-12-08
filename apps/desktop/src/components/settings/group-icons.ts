import {
  Bot,
  Folder,
  Info,
  Pencil,
  Plug,
  Refresh,
  Sparkles,
  SunDim,
  type Icon,
} from '@/components/icons'
import type { SettingsGroupId } from './sections'

/** The glyph each Settings page wears, on the Mac sidebar and the iPhone list alike. */
export const SETTINGS_GROUP_ICONS: Record<SettingsGroupId, Icon> = {
  sync: Refresh,
  agents: Bot,
  integrations: Plug,
  ai: Sparkles,
  appearance: SunDim,
  writing: Pencil,
  vault: Folder,
  about: Info,
}

/**
 * Pages that start a new cluster in the list: what connects to the vault
 * (sync, the AIs, apps), how Kore looks and behaves, then the vault itself.
 */
export const SETTINGS_GROUP_BREAKS: ReadonlySet<SettingsGroupId> = new Set(['appearance', 'vault'])

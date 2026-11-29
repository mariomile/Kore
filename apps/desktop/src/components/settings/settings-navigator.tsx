import type { ReactElement } from 'react'
import { cn } from '@/lib/utils'
import { SETTINGS_GROUP_BREAKS, SETTINGS_GROUP_ICONS } from './group-icons'
import type { SettingsGroupId } from './sections'
import type { VisibleSettingsGroup } from './use-visible-settings-sections'

interface SettingsNavigatorProps {
  groups: readonly VisibleSettingsGroup[]
  activeGroupId: SettingsGroupId
  onSelectGroup: (id: SettingsGroupId) => void
  className?: string
}

/**
 * Settings' page navigation on the Mac: one row per page with its glyph,
 * clustered by space (never a divider) into what connects to the vault, how
 * Kore looks and behaves, and the vault itself.
 */
export function SettingsNavigator({
  groups,
  activeGroupId,
  onSelectGroup,
  className,
}: SettingsNavigatorProps): ReactElement {
  return (
    <nav aria-label="Settings pages" className={cn('flex flex-col gap-0.5', className)}>
      {groups.map((group) => {
        const isActive = group.id === activeGroupId
        const GroupIcon = SETTINGS_GROUP_ICONS[group.id]
        return (
          <button
            key={group.id}
            type="button"
            aria-current={isActive ? 'page' : undefined}
            onClick={() => onSelectGroup(group.id)}
            className={cn(
              'group flex h-8 items-center gap-2.5 rounded-md px-2.5 text-left text-sm font-medium outline-none transition-colors duration-150',
              SETTINGS_GROUP_BREAKS.has(group.id) && 'mt-3.5',
              isActive
                ? 'bg-surface-active text-text'
                : 'text-text-secondary hover:bg-surface-hover hover:text-text',
            )}
          >
            <GroupIcon
              aria-hidden
              className={cn(
                'size-4 shrink-0 transition-colors duration-150',
                isActive ? 'text-text' : 'text-text-muted group-hover:text-text-secondary',
              )}
            />
            {group.title}
          </button>
        )
      })}
    </nav>
  )
}

import type { ReactElement } from 'react'
import { ChevronRight, Folder } from '@/components/icons'
import { SETTINGS_GROUP_ICONS } from '@/components/settings/group-icons'
import { SETTINGS_GROUPS, type SettingsGroupId } from '@/components/settings/sections'
import { SettingsGroup, SettingsNavRow } from '@/mobile/settings-list'

export interface MobileSettingsHomeProps {
  /** The open vault's name, or null before one is open. */
  vaultName: string | null
  /** One muted line under the vault name (where it lives, sync state). */
  vaultDetail: string | undefined
  onOpenVault: () => void
  /** The muted current value a page row shows before its chevron, if any. */
  pageValues: Partial<Record<SettingsGroupId, string | undefined>>
  onOpenPage: (id: SettingsGroupId) => void
}

/**
 * The page rows in the Mac sidebar's order, in three clusters. Vault has no
 * row: the vault card above the list is its way in.
 */
const PAGE_CLUSTERS: readonly (readonly SettingsGroupId[])[] = [
  ['sync', 'agents', 'integrations'],
  ['ai', 'appearance', 'writing'],
  ['about'],
]

function pageTitle(id: SettingsGroupId): string {
  return SETTINGS_GROUPS.find((group) => group.id === id)?.title ?? id
}

/**
 * The iPhone Settings list: the open vault on top (opening the Vault page),
 * then one row per page in the Mac sidebar's order and clusters, each opening
 * its page as a card.
 */
export function MobileSettingsHome({
  vaultName,
  vaultDetail,
  onOpenVault,
  pageValues,
  onOpenPage,
}: MobileSettingsHomeProps): ReactElement {
  return (
    <>
      <button
        type="button"
        onClick={onOpenVault}
        className="flex w-full items-center gap-3.5 rounded-xl border border-border bg-surface px-4 py-3.5 text-left transition-colors active:bg-surface-hover"
      >
        <span className="flex size-11 shrink-0 items-center justify-center rounded-full bg-surface-active text-text-secondary">
          <Folder aria-hidden className="size-5" />
        </span>
        <span className="min-w-0 flex-1">
          <span className="block truncate text-[17px] font-semibold">{vaultName ?? '—'}</span>
          {vaultDetail !== undefined ? (
            <span className="block truncate text-sm text-text-secondary">{vaultDetail}</span>
          ) : null}
        </span>
        <ChevronRight aria-hidden className="size-4 shrink-0 text-text-muted" />
      </button>
      {PAGE_CLUSTERS.map((cluster) => (
        <SettingsGroup key={cluster[0]}>
          {cluster.map((id) => {
            const PageIcon = SETTINGS_GROUP_ICONS[id]
            return (
              <SettingsNavRow
                key={id}
                label={pageTitle(id)}
                value={pageValues[id]}
                leading={<PageIcon aria-hidden className="size-5 shrink-0 text-text-secondary" />}
                onPress={() => onOpenPage(id)}
              />
            )
          })}
        </SettingsGroup>
      ))}
    </>
  )
}

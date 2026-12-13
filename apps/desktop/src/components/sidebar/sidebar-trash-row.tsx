import type { ReactElement } from 'react'
import { Trash } from '@/components/icons'
import { cn } from '@/lib/utils'
import { useCloudSync } from '@/providers/cloud-sync-provider'
import { useRouter } from '@/routing/router'
import { SidebarIconSlot } from './sidebar-icon-slot'
import { SIDEBAR_TREE_ITEM_CLASS, sidebarRowState } from './sidebar-row-style'

/**
 * Recently deleted, at the sidebar's foot (Mario, 2026-12-13): what any
 * device deleted, kept by Kore Cloud. Without Kore Cloud there is nothing
 * kept across devices, so the row is not there.
 */
export function SidebarTrashRow(): ReactElement | null {
  const { route, navigate } = useRouter()
  if (!useCloudSync()?.client) {
    return null
  }
  const active = route.kind === 'trash'
  return (
    <div className="flex-none px-2 pb-1">
      <button
        type="button"
        aria-current={active ? 'page' : undefined}
        onClick={() => navigate({ kind: 'trash' })}
        className={cn(SIDEBAR_TREE_ITEM_CLASS, 'pl-2.5', sidebarRowState(active))}
      >
        <SidebarIconSlot>
          <Trash className="size-4" />
        </SidebarIconSlot>
        <span className="min-w-0 flex-1 truncate text-xs font-medium">Recently deleted</span>
      </button>
    </div>
  )
}

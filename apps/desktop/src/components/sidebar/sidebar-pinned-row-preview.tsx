import type { ReactElement, ReactNode } from 'react'
import { AgentAvatar } from '@/components/agent-presence/agent-avatar'
import { Note, Sun } from '@/components/icons'
import { cn } from '@/lib/utils'
import { SidebarIconSlot } from './sidebar-icon-slot'
import { SIDEBAR_TREE_ITEM_CLASS, sidebarRowState } from './sidebar-row-style'

interface SidebarPinnedRowPreviewProps {
  label: string
  active: boolean
  /** The row's glyph (a note, a day, a folder or a type). */
  icon: ReactNode
  /** Shown on hover or while selected, as the Folders and Types rows do. */
  count?: number | undefined
  overlay?: boolean
  placeholder?: boolean
  /** An agent is reading this note right now (agent presence). */
  agentReading?: string | null
}

/**
 * One row of the Pinned shelf, as it sits in the list, as the drag overlay,
 * or as the gap a dragged row leaves: pinned notes and pinned folders and
 * types share it, so the shelf reads as one list.
 */
export function SidebarPinnedRowPreview({
  active,
  label,
  icon,
  count,
  overlay = false,
  placeholder = false,
  agentReading = null,
}: SidebarPinnedRowPreviewProps): ReactElement {
  const stateClass = placeholder
    ? 'bg-surface-hover text-transparent'
    : overlay
      ? 'bg-surface text-text-secondary shadow-sm'
      : sidebarRowState(active)

  return (
    <span className={cn(SIDEBAR_TREE_ITEM_CLASS, 'group touch-none px-2.5', stateClass)}>
      <span className={cn('contents', placeholder && 'invisible')}>
        <SidebarIconSlot>
          <span className={cn('flex', active && 'text-accent')}>{icon}</span>
        </SidebarIconSlot>
        <span className="min-w-0 flex-1 truncate text-xs font-medium">{label}</span>
        {count === undefined ? null : (
          <span
            className={cn(
              'flex-none text-2xs tabular-nums text-text-muted transition-opacity duration-[50ms]',
              !active && 'opacity-0 group-hover:opacity-100',
            )}
          >
            {count}
          </span>
        )}
      </span>
      {agentReading !== null && !placeholder ? (
        <span title={`${agentReading} is reading this note`} className="flex flex-none">
          <AgentAvatar agent={agentReading} size="xs" working />
        </span>
      ) : null}
    </span>
  )
}

/** A pinned note's glyph: the sun for a daily note, as on the Daily nav row. */
export function PinnedNoteGlyph({ daily }: { daily: boolean }): ReactElement {
  const Icon = daily ? Sun : Note
  return <Icon aria-hidden className="size-3.5" />
}

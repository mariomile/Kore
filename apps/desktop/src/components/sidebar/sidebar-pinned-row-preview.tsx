import type { ReactElement } from 'react'
import { AgentAvatar } from '@/components/agent-presence/agent-avatar'
import { cn } from '@/lib/utils'
import { SIDEBAR_ROW_HEIGHT_CLASS, sidebarRowState } from './sidebar-row-style'

interface SidebarPinnedRowPreviewProps {
  label: string
  active: boolean
  overlay?: boolean
  placeholder?: boolean
  /** An agent is reading this note right now (agent presence). */
  agentReading?: string | null
}

export function SidebarPinnedRowPreview({
  active,
  label,
  overlay = false,
  placeholder = false,
  agentReading = null,
}: SidebarPinnedRowPreviewProps): ReactElement {
  const stateClass = placeholder
    ? 'bg-surface-hover text-transparent'
    : overlay
      ? 'bg-surface text-text-secondary'
      : sidebarRowState(active)

  return (
    <span
      className={cn(
        SIDEBAR_ROW_HEIGHT_CLASS,
        'group flex w-full touch-none items-center rounded-md leading-5 transition-colors duration-[50ms]',
        stateClass,
        overlay && 'shadow-sm',
      )}
    >
      <span className={cn('min-w-0 flex-1 pl-3 pr-2.5 text-left', placeholder && 'invisible')}>
        <span className="block truncate text-xs font-medium">{label}</span>
      </span>
      {agentReading !== null && !placeholder ? (
        <span title={`${agentReading} is reading this note`} className="mr-2 flex flex-none">
          <AgentAvatar agent={agentReading} size="xs" working />
        </span>
      ) : null}
    </span>
  )
}

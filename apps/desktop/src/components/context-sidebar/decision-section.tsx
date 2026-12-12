import { useMemo, type ReactElement } from 'react'
import { latestDecision } from '@kore/core'
import { useNoteSource } from '@/lib/notes/use-note-source'
import { SidebarSection } from './sidebar-section'

/**
 * "Latest decision": the newest entry under the note's Decisions heading
 * ({@link latestDecision}), so a project page answers "where did we land?"
 * without scrolling. Hidden on notes that keep no decisions section.
 */
export function DecisionSection({ path }: { path: string }): ReactElement | null {
  const { source } = useNoteSource(path)
  const decision = useMemo(
    () => (source === undefined || source === null ? null : latestDecision(source)),
    [source],
  )
  if (decision === null) {
    return null
  }
  return (
    <SidebarSection storageKey="decision" title="Latest decision">
      <p className="mx-1 rounded-xl bg-surface-sunken px-3 py-2.5 text-[13px] leading-snug text-text-secondary">
        {decision}
      </p>
    </SidebarSection>
  )
}

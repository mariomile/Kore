import type { ReactElement } from 'react'
import { OnThisDayList } from '@/components/on-this-day/on-this-day-list'
import { hasOnThisDay, useOnThisDay } from '@/components/on-this-day/use-on-this-day'
import { useBacklinkNavigation } from '@/hooks/use-backlink-navigation'
import { SidebarSection } from './sidebar-section'

interface OnThisDaySectionProps {
  /** The daily note's ISO date. */
  date: string
}

/**
 * "On this day" in the daily context sidebar: notes created that day and the
 * same day in earlier years. Renders nothing when the vault has nothing for
 * the day, like Similar notes: an empty box would only advertise a gap.
 * Starts closed (Mario, 2026-12-13), like the iPhone section.
 */
export function OnThisDaySection({ date }: OnThisDaySectionProps): ReactElement | null {
  const onThisDay = useOnThisDay(date)
  const { openSource } = useBacklinkNavigation()
  if (!hasOnThisDay(onThisDay)) {
    return null
  }
  return (
    <SidebarSection storageKey="onThisDay" title="On this day" defaultOpen={false}>
      <OnThisDayList date={date} onThisDay={onThisDay} onOpen={openSource} />
    </SidebarSection>
  )
}

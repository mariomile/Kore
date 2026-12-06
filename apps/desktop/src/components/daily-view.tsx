import type { ReactElement } from 'react'
import { DailyPage } from '@/components/daily-page'
import { DailyStream, type DailyStreamProps } from '@/components/daily-stream'
import { useSettings } from '@/providers/settings-provider'

/** The daily notes in the layout the user picked (Settings → Editor). */
export function DailyView({ target }: DailyStreamProps): ReactElement {
  const { settings } = useSettings()
  return settings.dailyLayout === 'stream' ? (
    <DailyStream target={target} />
  ) : (
    <DailyPage target={target} />
  )
}

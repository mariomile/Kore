import { useCallback, useState, type ReactElement } from 'react'
import { DailyPage } from '@/components/daily-page'
import { DailyStream, type DailyStreamProps } from '@/components/daily-stream'
import { DailyZoomContext } from '@/components/daily-month/daily-zoom'
import { MonthZoom } from '@/components/daily-month/month-zoom'
import { usePinch } from '@/hooks/use-pinch'
import { useSettings } from '@/providers/settings-provider'

/**
 * The daily notes in the layout the user picked (Settings → Editor). Pinch
 * in (or the month button by the date pill) zooms out to the month.
 */
export function DailyView({ target }: DailyStreamProps): ReactElement {
  const { settings } = useSettings()
  // Only a flag here: the day it zoomed out from is resolved inside the month
  // view, so the view never subscribes to the focused day (that would
  // re-render every mounted day editor on each focus move).
  const [zoomed, setZoomed] = useState(false)
  const [surface, setSurface] = useState<HTMLElement | null>(null)

  const openMonth = useCallback(() => setZoomed(true), [])
  const closeMonth = useCallback(() => setZoomed(false), [])
  usePinch(zoomed ? null : surface, { onPinchIn: openMonth })

  return (
    <DailyZoomContext value={openMonth}>
      <div ref={setSurface} className="relative h-full">
        {settings.dailyLayout === 'stream' ? (
          <DailyStream target={target} />
        ) : (
          <DailyPage target={target} />
        )}
        {zoomed ? <MonthZoom onClose={closeMonth} /> : null}
      </div>
    </DailyZoomContext>
  )
}

import { createContext, use } from 'react'

/** Zooms the enclosing daily view out to the month of the day being read. */
export const DailyZoomContext = createContext<(() => void) | null>(null)

/** The enclosing daily view's "open the month", or null outside one. */
export function useOpenMonth(): (() => void) | null {
  return use(DailyZoomContext)
}

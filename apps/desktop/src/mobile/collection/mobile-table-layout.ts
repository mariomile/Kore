import type { TagProperty } from '@kore/core'
import { mobileColumnWidth } from './mobile-type-view'

/** The compact row-number rail. */
export const NUMBER_WIDTH = 32
/** The title column: balanced for titles while showing columns beside it. */
export const TITLE_WIDTH = 166
/** Minimum horizontal viewport (px) kept open for scrollable columns when freezing on narrow screens. */
const MIN_PAN_VIEWPORT_WIDTH = 72

/** How the table's columns split into a frozen prefix and a panning track. */
export interface FrozenColumnLayout {
  /** Leading columns actually frozen (number + title count as one). */
  frozenCount: number
  frozenPropCount: number
  frozenProps: TagProperty[]
  scrollingProps: TagProperty[]
  frozenPropWidths: number[]
  scrollingPropWidths: number[]
  /** The number rail plus the title column. */
  baseLeftWidth: number
  /** The pinned prefix's width; `0` when nothing is frozen. */
  frozenWidth: number
  /** Everything that pans sideways. */
  panTrackWidth: number
}

/**
 * Split the columns at `frozenColumns`. On narrow phones the frozen prefix
 * steps down whenever it would overflow the viewport or trap the remaining
 * columns in an unreachable track.
 */
export function frozenColumnLayout(
  properties: readonly TagProperty[],
  frozenColumns: number,
  viewportWidth: number | null,
): FrozenColumnLayout {
  const widths = properties.map(mobileColumnWidth)
  const baseWidth = NUMBER_WIDTH + TITLE_WIDTH
  let count = Math.min(Math.max(0, frozenColumns), 1 + properties.length)
  if (viewportWidth !== null && viewportWidth > 0) {
    while (count > 0) {
      const candidatePropWidths = widths.slice(0, count - 1)
      const candidateFrozenWidth =
        baseWidth + candidatePropWidths.reduce((sum, width) => sum + width, 0)
      const hasMoreColumns = count < 1 + properties.length
      const maxAllowed = hasMoreColumns ? viewportWidth - MIN_PAN_VIEWPORT_WIDTH : viewportWidth
      if (candidateFrozenWidth <= maxAllowed) {
        break
      }
      count -= 1
    }
  }
  const propCount = Math.max(0, count - 1)
  const leftProps = properties.slice(0, propCount)
  const rightProps = properties.slice(propCount)
  const leftWidths = widths.slice(0, propCount)
  const rightWidths = widths.slice(propCount)
  const pinnedWidth =
    count === 0 ? 0 : baseWidth + leftWidths.reduce((sum, width) => sum + width, 0)
  const rightWidth = rightWidths.reduce((sum, width) => sum + width, 0)
  return {
    frozenCount: count,
    frozenPropCount: propCount,
    frozenProps: leftProps,
    scrollingProps: rightProps,
    frozenPropWidths: leftWidths,
    scrollingPropWidths: rightWidths,
    baseLeftWidth: baseWidth,
    frozenWidth: pinnedWidth,
    panTrackWidth: count === 0 ? baseWidth + rightWidth : rightWidth,
  }
}

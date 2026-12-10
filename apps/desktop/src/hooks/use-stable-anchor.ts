import { useMemo } from 'react'

/**
 * A popover anchor that outlives its element: the editor can redraw what
 * was clicked right after the click (a link's label, a widget), leaving the
 * element detached, where it would measure at the window's corner. Then the
 * box it had when the popover opened is used.
 */
export function useStableAnchor(element: HTMLElement): { getBoundingClientRect: () => DOMRect } {
  return useMemo(() => {
    const opened = element.getBoundingClientRect()
    return {
      getBoundingClientRect: () => (element.isConnected ? element.getBoundingClientRect() : opened),
    }
  }, [element])
}

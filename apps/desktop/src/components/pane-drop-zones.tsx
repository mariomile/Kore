import { createContext, use, type ReactElement } from 'react'
import { useDndContext, useDroppable } from '@dnd-kit/core'
import type { PaneSide } from '@kore/core'
import { SplitDown, SplitRight } from '@/components/icons'
import { zoneDropId } from '@/lib/tab-drop'
import { cn } from '@/lib/utils'
import type { PaneDropZone } from '@/providers/panes-provider'

/**
 * Whether a tab is being dragged anywhere in the workspace frame. The frame's
 * `DndContext` provides it; the default keeps a pane rendered outside the
 * frame (the note window, tests) free of drop zones.
 */
export const PaneDragContext = createContext<{ dragging: boolean }>({ dragging: false })

const SIDES: readonly PaneSide[] = ['left', 'right', 'top', 'bottom']

/** Where each edge's hit band sits over a pane: its outer quarter. */
const BAND_CLASS: Record<PaneSide, string> = {
  left: 'inset-y-0 left-0 w-1/4',
  right: 'inset-y-0 right-0 w-1/4',
  top: 'inset-x-0 top-0 h-1/4',
  bottom: 'inset-x-0 bottom-0 h-1/4',
}

/**
 * A whole split's edges: a thin rim along the outside, so a page can run the
 * full width or height (a chat under two notes). Thinner than any pane's
 * band, so it wins where they overlap (see `tabDropCollision`).
 */
const RIM_CLASS: Record<PaneSide, string> = {
  left: 'inset-y-0 left-0 w-5',
  right: 'inset-y-0 right-0 w-5',
  top: 'inset-x-0 top-0 h-5',
  bottom: 'inset-x-0 bottom-0 h-5',
}

/** The half of the card the new pane would take, shown while the pointer is on its edge. */
const PREVIEW_CLASS: Record<PaneDropZone, string> = {
  center: 'inset-0',
  left: 'inset-y-0 left-0 w-1/2',
  right: 'inset-y-0 right-0 w-1/2',
  top: 'inset-x-0 top-0 h-1/2',
  bottom: 'inset-x-0 bottom-0 h-1/2',
}

const PREVIEW_LABEL: Record<PaneDropZone, string> = {
  center: 'Open here',
  left: 'Open on the left',
  right: 'Open on the right',
  top: 'Open above',
  bottom: 'Open below',
}

interface PaneDropZonesProps {
  /** The pane (or the main pane) this overlay covers. */
  nodeId: string
  /**
   * `pane`: the middle shows the page here, the edges open a pane beside.
   * `split`: a whole split's outer rim only (its panes draw their own).
   */
  shape?: 'pane' | 'split'
}

/**
 * The regions a dragged page can land on, over one pane's card: the middle
 * shows it in this pane, each edge's outer quarter opens a new pane on that
 * side. While the pointer is on one, the part of the card the page would
 * take is tinted and named. They exist only while a drag is in flight: an
 * always-mounted overlay would swallow every click meant for the editor
 * underneath, and a droppable registered before its element exists is
 * measured as nothing and never wins a collision.
 */
export function PaneDropZones({ nodeId, shape = 'pane' }: PaneDropZonesProps): ReactElement | null {
  const { dragging } = use(PaneDragContext)
  const { over } = useDndContext()
  if (!dragging) {
    return null
  }
  const center = shape === 'pane'
  const bands = center ? BAND_CLASS : RIM_CLASS
  const overZone = (center ? (['center', ...SIDES] as const) : SIDES).find(
    (zone) => over?.id === zoneDropId(nodeId, zone),
  )
  // The edge bands sit over the middle one and win the collision (see
  // `tabDropCollision`), so the middle only has to cover the card. Corners
  // belong to two bands; dnd-kit's centre-distance sort sends the pointer to
  // whichever edge it sits deeper in.
  return (
    <div
      data-testid={center ? 'pane-drop-zones' : 'split-drop-rim'}
      className={cn('absolute inset-0', center ? 'z-20' : 'pointer-events-none z-30')}
    >
      {center ? <PaneDropZone nodeId={nodeId} zone="center" className="inset-0" /> : null}
      {SIDES.map((side) => (
        <PaneDropZone key={side} nodeId={nodeId} zone={side} className={bands[side]} />
      ))}
      {overZone === undefined ? null : <DropPreview zone={overZone} />}
    </div>
  )
}

/** One hit region, invisible: the preview draws what it means. */
function PaneDropZone({
  nodeId,
  zone,
  className,
}: {
  nodeId: string
  zone: PaneDropZone
  className: string
}): ReactElement {
  const id = zoneDropId(nodeId, zone)
  const { setNodeRef } = useDroppable({ id, data: { kind: 'zone', nodeId, zone } })
  return <div ref={setNodeRef} data-testid={id} className={cn('absolute', className)} />
}

function DropPreview({ zone }: { zone: PaneDropZone }): ReactElement {
  const Icon = zone === 'top' || zone === 'bottom' ? SplitDown : SplitRight
  return (
    <div
      aria-hidden
      className={cn(
        'pointer-events-none absolute grid place-items-center rounded-xl bg-accent/10 ring-[1.5px] ring-accent/55 ring-inset',
        PREVIEW_CLASS[zone],
      )}
    >
      <span className="flex items-center gap-1.5 rounded-full bg-accent-fill px-3 py-1.5 text-xs font-medium text-text-on-brand">
        <Icon aria-hidden className="size-3.5" />
        {PREVIEW_LABEL[zone]}
      </span>
    </div>
  )
}

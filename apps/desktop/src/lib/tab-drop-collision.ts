import { closestCenter, pointerWithin, type CollisionDetection } from '@dnd-kit/core'

/**
 * Where a dragged tab lands. A pane's `right`/`below` zone beats its centre,
 * and any zone beats a tab pill underneath: the dragged pill follows the
 * pointer, so it would otherwise win every collision over a card. A pointer
 * still inside some droppable but in no zone is over a pill, and falls back
 * to `closestCenter`, which is what reordering a strip wants. A pointer
 * inside nothing at all is a drag abandoned over the sidebar, a resize
 * handle or the gutter: it must resolve to no target, or `closestCenter`
 * would hand it the nearest pane and move the tab there.
 */
type Hit = ReturnType<CollisionDetection>[number]
type Args = Parameters<CollisionDetection>[0]

/** The side a zone id names: `zone:<node>:<side>`. */
function sideOf(id: string | number): string {
  const text = String(id)
  return text.slice(text.lastIndexOf(':') + 1)
}

function area(args: Args, id: string | number): number {
  const rect = args.droppableRects.get(id)
  return rect === undefined ? Infinity : rect.width * rect.height
}

/**
 * Where the pointer sits across an edge band: 0 at the pane's outer edge,
 * 1 at the band's inner edge.
 */
function depth(args: Args, id: string | number, pointer: Args['pointerCoordinates']): number {
  const rect = args.droppableRects.get(id)
  if (rect === undefined || pointer === null) {
    return Infinity
  }
  switch (sideOf(id)) {
    case 'left':
      return (pointer.x - rect.left) / rect.width
    case 'right':
      return (rect.right - pointer.x) / rect.width
    case 'top':
      return (pointer.y - rect.top) / rect.height
    default:
      return (rect.bottom - pointer.y) / rect.height
  }
}

export function tabDropCollision(args: Args): ReturnType<CollisionDetection> {
  const within = pointerWithin(args)
  const zones = within.filter((hit) => String(hit.id).startsWith('zone:'))
  const edge = zones.filter((hit) => !String(hit.id).endsWith(':center'))
  if (edge.length > 0) {
    // Where two bands of one side overlap (a split's outer rim over the
    // pane band under it), the thinnest wins. Bands of different sides meet
    // in a corner, where the side whose outer edge is nearer wins.
    const thinnest = new Map<string, Hit>()
    for (const hit of edge) {
      const held = thinnest.get(sideOf(hit.id))
      if (held === undefined || area(args, hit.id) < area(args, held.id)) {
        thinnest.set(sideOf(hit.id), hit)
      }
    }
    const pointer = args.pointerCoordinates
    return [...thinnest.values()].sort(
      (left, right) => depth(args, left.id, pointer) - depth(args, right.id, pointer),
    )
  }
  if (zones.length > 0) {
    return zones
  }
  if (within.length === 0) {
    return []
  }
  // Over a pill: reorder among pills, never toward a pane's zone.
  return closestCenter({
    ...args,
    droppableContainers: args.droppableContainers.filter(
      (container) => !String(container.id).startsWith('zone:'),
    ),
  })
}

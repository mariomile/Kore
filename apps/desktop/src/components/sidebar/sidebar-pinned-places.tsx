import { useCallback, useState, type MouseEvent, type ReactElement } from 'react'
import {
  closestCenter,
  DndContext,
  DragOverlay,
  PointerSensor,
  useSensor,
  useSensors,
  type DragEndEvent,
  type DragStartEvent,
} from '@dnd-kit/core'
import { SortableContext, useSortable, verticalListSortingStrategy } from '@dnd-kit/sortable'
import { errorMessage, foldTag, type PinnedPlace } from '@kore/core'
import { DragHaptics } from '@/components/drag-haptics'
import { PinnedPlaceIcon, routeForPinnedPlace } from '@/components/pins/pinned-place'
import type { VaultPins } from '@/hooks/use-vault-pins'
import { openNativeContextMenu } from '@/lib/native-menu/context-menu'
import { startOperation } from '@/lib/operations'
import { sortableTranslateStyle } from '@/lib/sortable-translate'
import type { Route } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { SidebarPinnedRowPreview } from './sidebar-pinned-row-preview'

function isPlaceActive(route: Route, place: PinnedPlace): boolean {
  if (route.kind !== 'allNotes') {
    return false
  }
  return place.kind === 'folder'
    ? route.filter.kind === 'folder' && route.filter.folder === place.target
    : route.filter.kind === 'tag' && foldTag(route.filter.tag) === foldTag(place.target)
}

/** A pinned place as a Pinned shelf row: its glyph, name and count. */
function PlaceRow({
  place,
  ...state
}: {
  place: PinnedPlace
  active: boolean
  overlay?: boolean
  placeholder?: boolean
}): ReactElement {
  return (
    <SidebarPinnedRowPreview
      {...state}
      label={place.label}
      count={place.count}
      icon={<PinnedPlaceIcon place={place} className="size-3.5" emojiClassName="text-xs" />}
    />
  )
}

/**
 * The folders and types at the top of the Pinned shelf, above the pinned
 * notes: one row each (icon, name, count on hover), dragged to reorder,
 * right-clicked to unpin. The order is the vault's, shared with every
 * device and Kore Native.
 */
export function SidebarPinnedPlaces({ pins }: { pins: VaultPins }): ReactElement | null {
  const { places, move } = pins
  const [dragging, setDragging] = useState<string | null>(null)
  const sensors = useSensors(useSensor(PointerSensor, { activationConstraint: { distance: 4 } }))
  const handleDragStart = useCallback((event: DragStartEvent): void => {
    setDragging(String(event.active.id))
  }, [])
  const handleDragEnd = useCallback(
    (event: DragEndEvent): void => {
      setDragging(null)
      if (event.over !== null) {
        move(String(event.active.id), String(event.over.id))
      }
    },
    [move],
  )
  const draggedPlace = places.find((place) => place.key === dragging)

  if (places.length === 0) {
    return null
  }

  return (
    <DndContext
      sensors={sensors}
      collisionDetection={closestCenter}
      onDragStart={handleDragStart}
      onDragEnd={handleDragEnd}
      onDragCancel={() => setDragging(null)}
    >
      <DragHaptics />
      <SortableContext
        items={places.map((place) => place.key)}
        strategy={verticalListSortingStrategy}
      >
        <ul aria-label="Pinned folders and types" className="mt-2 flex flex-col space-y-px">
          {places.map((place) => (
            <SortablePlaceRow key={place.key} place={place} pins={pins} />
          ))}
        </ul>
      </SortableContext>
      <DragOverlay>
        {draggedPlace === undefined ? null : (
          <PlaceRow place={draggedPlace} active={false} overlay />
        )}
      </DragOverlay>
    </DndContext>
  )
}

function SortablePlaceRow({ place, pins }: { place: PinnedPlace; pins: VaultPins }): ReactElement {
  const { route, navigate } = useRouter()
  const active = isPlaceActive(route, place)
  const { isDragging, listeners, setNodeRef, transform, transition } = useSortable({
    id: place.key,
  })
  const { toggle } = pins
  const handleContextMenu = useCallback(
    (event: MouseEvent<HTMLButtonElement>): void => {
      event.preventDefault()
      event.stopPropagation()
      void openNativeContextMenu({
        items: [{ text: 'Unpin from Sidebar', action: () => toggle(place.pin) }],
      }).catch((cause: unknown) => {
        startOperation('Opening pinned menu').fail(errorMessage(cause))
      })
    },
    [place.pin, toggle],
  )
  return (
    <li>
      <button
        ref={setNodeRef}
        type="button"
        style={sortableTranslateStyle(transform, transition)}
        onClick={() => navigate(routeForPinnedPlace(place))}
        onContextMenu={handleContextMenu}
        aria-current={active ? 'page' : undefined}
        className="block w-full"
        {...listeners}
      >
        <PlaceRow place={place} active={active} placeholder={isDragging} />
      </button>
    </li>
  )
}

import { useCallback, useState, type ReactElement } from 'react'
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
import { SortableContext, verticalListSortingStrategy } from '@dnd-kit/sortable'
import { displayNoteTitle } from '@kore/core'
import { usePinnedNotes } from '@/hooks/use-pinned-notes'
import { useVaultPins } from '@/hooks/use-vault-pins'
import { useReorderPinnedNotes } from '@/hooks/use-reorder-pinned-notes'
import { formatDayLabel } from '@/lib/dates'
import { useSettings } from '@/providers/settings-provider'
import { routeForPath, routesEqual } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { SidebarPinnedPlaces } from './sidebar-pinned-places'
import { PinnedNoteGlyph, SidebarPinnedRowPreview } from './sidebar-pinned-row-preview'
import { SidebarSortablePinnedRow } from './sidebar-sortable-pinned-row'
import { SidebarSortableSection } from './sidebar-sortable-section'
import { DragHaptics } from '@/components/drag-haptics'
import { cn } from '@/lib/utils'

/**
 * The sidebar's Pinned shelf: the pinned folders and types first (the
 * vault's `.kore.json` list), then every pinned note, each group in its own
 * order. Hidden entirely while nothing is pinned — an empty shelf is sidebar
 * noise, not an affordance.
 */
export function SidebarPinned(): ReactElement | null {
  const pinned = usePinnedNotes()
  const pins = useVaultPins()
  const reorder = useReorderPinnedNotes(pinned)
  const { settings } = useSettings()
  const { route } = useRouter()
  const [activePath, setActivePath] = useState<string | null>(null)
  const sensors = useSensors(useSensor(PointerSensor, { activationConstraint: { distance: 4 } }))
  const activeNote =
    activePath === null ? undefined : pinned.find((note) => note.path === activePath)
  const handleDragStart = useCallback((event: DragStartEvent): void => {
    setActivePath(String(event.active.id))
  }, [])
  const handleDragEnd = useCallback(
    (event: DragEndEvent): void => {
      const activeId = String(event.active.id)
      setActivePath(null)
      if (event.over === null) {
        return
      }
      reorder(activeId, String(event.over.id))
    },
    [reorder],
  )
  const handleDragCancel = useCallback((): void => {
    setActivePath(null)
  }, [])

  if (pinned.length === 0 && pins.places.length === 0) {
    return null
  }

  return (
    <SidebarSortableSection id="pinned">
      <SidebarPinnedPlaces pins={pins} />
      <DndContext
        sensors={sensors}
        collisionDetection={closestCenter}
        onDragStart={handleDragStart}
        onDragEnd={handleDragEnd}
        onDragCancel={handleDragCancel}
      >
        <DragHaptics />
        <SortableContext
          items={pinned.map((note) => note.path)}
          strategy={verticalListSortingStrategy}
        >
          <ul
            className={cn('flex flex-col space-y-px', pins.places.length === 0 ? 'mt-2' : 'mt-px')}
          >
            {pinned.map((note) => (
              <SidebarSortablePinnedRow key={note.path} note={note} />
            ))}
          </ul>
        </SortableContext>
        <DragOverlay>
          {activeNote === undefined ? null : (
            <SidebarPinnedRowPreview
              active={routesEqual(route, routeForPath(activeNote.path))}
              overlay
              icon={<PinnedNoteGlyph daily={activeNote.dailyDate !== null} />}
              label={
                activeNote.dailyDate === null
                  ? displayNoteTitle(activeNote.title)
                  : formatDayLabel(activeNote.dailyDate, settings.dateFormat)
              }
            />
          )}
        </DragOverlay>
      </DndContext>
    </SidebarSortableSection>
  )
}

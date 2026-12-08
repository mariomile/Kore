import { useState, type ReactElement } from 'react'
import {
  closestCenter,
  DndContext,
  PointerSensor,
  useSensor,
  useSensors,
  type DragEndEvent,
} from '@dnd-kit/core'
import { SortableContext, useSortable, verticalListSortingStrategy } from '@dnd-kit/sortable'
import type { PinnedPlace } from '@kore/core'
import { ChevronRight, GripVertical, Note, PinOff, Plus } from '@/components/icons'
import { PinnedPlaceIcon, routeForPinnedPlace } from '@/components/pins/pinned-place'
import { useFolderTree } from '@/hooks/use-folder-tree'
import { useVaultPins, type VaultPins } from '@/hooks/use-vault-pins'
import { haptic } from '@/lib/haptics'
import { sortableTranslateStyle } from '@/lib/sortable-translate'
import { cn } from '@/lib/utils'
import { FolderRow } from '@/mobile/folder-row'
import { PinPickerDrawer } from '@/mobile/pin-picker-drawer'
import { SearchInput } from '@/mobile/search-input'
import { useBarHeightVar } from '@/mobile/use-bar-height'
import { useRouter } from '@/routing/router'

const CHEVRON = <ChevronRight aria-hidden className="size-4 shrink-0 text-text-muted" />
const CARD_CLASS = 'overflow-hidden rounded-xl border border-border bg-surface p-1'

/** "1 note" / "212 notes". */
function noteCountLabel(count: number): string {
  return `${count.toLocaleString()} ${count === 1 ? 'note' : 'notes'}`
}

/**
 * The Notes tab's home on iPhone, the Mac sidebar's twin: the search field,
 * the folders and types pinned to the vault (the same `.kore.json` list the
 * Mac and Kore Native read), then one row into All notes. Edit reorders and
 * unpins, and adds a folder or type from a picker. The search field hands
 * off to All notes with its search focused: one search, one list.
 */
export function MobileNotesHome(): ReactElement {
  const { navigate } = useRouter()
  const { scopeRef, barRef } = useBarHeightVar('--mobile-header-height')
  const pins = useVaultPins()
  const tree = useFolderTree()
  const [editing, setEditing] = useState(false)
  const [adding, setAdding] = useState(false)
  const { places } = pins

  return (
    <div ref={scopeRef} className="relative flex h-full w-screen flex-col">
      <h1 className="sr-only">Notes</h1>
      <header
        ref={barRef}
        className="mobile-glass-bar absolute inset-x-0 top-0 z-30 px-4 pb-2"
        style={{ paddingTop: 'calc(env(safe-area-inset-top) + 0.25rem)' }}
      >
        <SearchInput
          placeholder="Search anything…"
          aria-label="Search notes"
          value=""
          onValueChange={() => {}}
          // The home has no results of its own: focusing hands off to All
          // notes, which arrives with its search focused.
          onFocus={(event) => {
            event.currentTarget.blur()
            navigate({ kind: 'allNotes', filter: { kind: 'all' } }, { focusEditor: true })
          }}
        />
      </header>
      <div
        className="min-h-0 flex-1 overflow-y-auto px-4 pb-[calc(var(--mobile-tab-bar-height,0px)+1.5rem)]"
        style={{ paddingTop: 'calc(var(--mobile-header-height, 0px) + 0.75rem)' }}
      >
        <section aria-labelledby="notes-home-pinned">
          <div className="flex h-11 items-center justify-between px-4">
            <h2 id="notes-home-pinned" className="text-[13px] font-medium text-text-muted">
              Pinned
            </h2>
            {places.length > 0 ? (
              <button
                type="button"
                onClick={() => {
                  haptic('selection')
                  setEditing((was) => !was)
                }}
                className="-mr-2 flex h-11 items-center px-2 text-[15px] font-medium text-accent active:opacity-60"
              >
                {editing ? 'Done' : 'Edit'}
              </button>
            ) : null}
          </div>
          <div className={CARD_CLASS}>
            {places.length === 0 ? (
              <p className="px-3 pt-3 pb-1 text-[15px] text-text-muted">
                Keep the folders and types you open most here.
              </p>
            ) : (
              <PinnedList pins={pins} editing={editing} />
            )}
            {editing || places.length === 0 ? (
              <ul>
                <FolderRow
                  icon={<Plus className="size-[18px] text-accent" />}
                  name="Add folder or type"
                  onPress={() => setAdding(true)}
                />
              </ul>
            ) : null}
          </div>
        </section>
        <div className={cn(CARD_CLASS, 'mt-6')}>
          <ul>
            <FolderRow
              icon={<Note className="size-[18px]" />}
              name="All notes"
              detail={tree === null ? undefined : noteCountLabel(tree.noteCount)}
              trailing={CHEVRON}
              onPress={() => navigate({ kind: 'allNotes', filter: { kind: 'all' } })}
            />
          </ul>
        </div>
      </div>
      <PinPickerDrawer open={adding} onOpenChange={setAdding} pins={pins} />
    </div>
  )
}

function PinnedList({ pins, editing }: { pins: VaultPins; editing: boolean }): ReactElement {
  const sensors = useSensors(useSensor(PointerSensor, { activationConstraint: { distance: 4 } }))
  const handleDragEnd = (event: DragEndEvent): void => {
    if (event.over !== null && event.active.id !== event.over.id) {
      haptic('selection')
      pins.move(String(event.active.id), String(event.over.id))
    }
  }
  return (
    <DndContext sensors={sensors} collisionDetection={closestCenter} onDragEnd={handleDragEnd}>
      <SortableContext
        items={pins.places.map((place) => place.key)}
        strategy={verticalListSortingStrategy}
      >
        <ul aria-label="Pinned folders and types">
          {pins.places.map((place) => (
            <PinnedRow key={place.key} place={place} pins={pins} editing={editing} />
          ))}
        </ul>
      </SortableContext>
    </DndContext>
  )
}

interface PinnedRowProps {
  place: PinnedPlace
  pins: VaultPins
  editing: boolean
}

function PinnedRow({ place, pins, editing }: PinnedRowProps): ReactElement {
  const { navigate } = useRouter()
  const { attributes, listeners, setNodeRef, setActivatorNodeRef, transform, transition } =
    useSortable({ id: place.key, disabled: !editing })
  const detail =
    place.kind === 'folder' ? noteCountLabel(place.count) : `Type · ${noteCountLabel(place.count)}`
  return (
    <FolderRow
      itemRef={setNodeRef}
      itemStyle={sortableTranslateStyle(transform, transition)}
      icon={<PinnedPlaceIcon place={place} className="size-[18px]" emojiClassName="text-base" />}
      name={place.label}
      detail={detail}
      trailing={editing ? undefined : CHEVRON}
      onPress={() => {
        if (!editing) {
          navigate(routeForPinnedPlace(place))
        }
      }}
      actions={
        editing ? (
          <>
            <button
              type="button"
              aria-label={`Unpin ${place.label}`}
              onClick={() => {
                haptic('selection')
                pins.toggle(place.pin)
              }}
              className="flex size-11 shrink-0 items-center justify-center rounded-full text-text-muted transition-colors active:bg-surface-hover"
            >
              <PinOff aria-hidden className="size-[18px]" />
            </button>
            <button
              type="button"
              ref={setActivatorNodeRef}
              aria-label={`Reorder ${place.label}`}
              className="flex size-11 shrink-0 touch-none items-center justify-center rounded-full text-text-muted"
              {...attributes}
              {...listeners}
            >
              <GripVertical aria-hidden className="size-[18px]" />
            </button>
          </>
        ) : null
      }
    />
  )
}

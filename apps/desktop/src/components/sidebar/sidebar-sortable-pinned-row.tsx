import { memo, useCallback, type MouseEvent, type ReactElement } from 'react'
import { useSortable } from '@dnd-kit/sortable'
import { useQueryClient } from '@tanstack/react-query'
import { displayNoteTitle, errorMessage } from '@kore/core'
import type { PinnedNote } from '@kore/core'
import { invalidatePinnedNotesCache, updatePinnedNotesCache } from '@/lib/notes/pinned-notes-cache'
import { useAgentReading } from '@/lib/agent-presence'
import { formatDayLabel } from '@/lib/dates'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { openNativeContextMenu } from '@/lib/native-menu/context-menu'
import { unpinNote } from '@/lib/note-pin'
import { startOperation } from '@/lib/operations'
import { sortableTranslateStyle } from '@/lib/sortable-translate'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { routeForPath, routesEqual } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { PinnedNoteGlyph, SidebarPinnedRowPreview } from './sidebar-pinned-row-preview'
import { isModEvent } from '@meowdown/core'

interface SidebarSortablePinnedRowProps {
  note: PinnedNote
}

export const SidebarSortablePinnedRow = memo(function SidebarSortablePinnedRow({
  note,
}: SidebarSortablePinnedRowProps): ReactElement {
  const { route } = useRouter()
  const navigateNoteLink = useNoteLinkNavigation()
  const { settings } = useSettings()
  const { graph } = useGraph()
  const queryClient = useQueryClient()
  const agentReading = useAgentReading(note.path)
  const target = routeForPath(note.path)
  const active = routesEqual(route, target)
  const label =
    note.dailyDate !== null
      ? formatDayLabel(note.dailyDate, settings.dateFormat)
      : displayNoteTitle(note.title)
  const { isDragging, listeners, setNodeRef, transform, transition } = useSortable({
    id: note.path,
  })
  const style = sortableTranslateStyle(transform, transition)
  const handleContextMenu = useCallback(
    (event: MouseEvent<HTMLButtonElement>): void => {
      event.preventDefault()
      event.stopPropagation()
      if (graph === null) {
        return
      }
      void openNativeContextMenu({
        items: [
          {
            text: 'Unpin Note',
            action: () => {
              updatePinnedNotesCache(queryClient, graph.root, (current) =>
                current?.filter((pinnedNote) => pinnedNote.path !== note.path),
              )

              void unpinNote(note.path, graph.generation).catch(() => {
                invalidatePinnedNotesCache(queryClient, graph.root)
              })
            },
          },
        ],
      }).catch((cause: unknown) => {
        startOperation('Opening note menu').fail(errorMessage(cause))
      })
    },
    [graph, note.path, queryClient],
  )

  return (
    <li>
      <button
        ref={setNodeRef}
        type="button"
        style={style}
        onClick={(event) => navigateNoteLink({ target, openInSplit: isModEvent(event) })}
        onContextMenu={handleContextMenu}
        aria-current={active ? 'page' : undefined}
        className="block w-full"
        {...listeners}
      >
        <SidebarPinnedRowPreview
          active={active}
          icon={<PinnedNoteGlyph daily={note.dailyDate !== null} />}
          label={label}
          placeholder={isDragging}
          agentReading={agentReading}
        />
      </button>
    </li>
  )
})

import { useCallback, useEffect, useMemo, useRef, type MouseEvent, type ReactElement } from 'react'
import { Virtualizer, type VirtualizerHandle } from 'virtua'
import {
  DENSITY_ROW_HEIGHT,
  mergeFolderItems,
  type FolderItem,
  type FolderTreeFolder,
  type LooseFile,
  type NoteListEntry,
} from '@kore/core'
import type { ListSelection } from '@/lib/selection/use-list-selection'
import { Notes } from '@/components/icons'
import { EmptyState } from '@/components/ui/empty-state'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'
import type { ModClickEvent } from '@/lib/windows/open-in-new-window'
import { useNoteOpensFor } from '@/lib/note-opens'
import { FileTableRow, FolderTableRow } from './folder-and-file-rows'
import { ALL_NOTES_GRID, AllNotesRow } from './all-notes-row'
import { TABLE_HEADER_CHROME } from './table-chrome'

interface AllNotesTableProps {
  /** `undefined` while the index query settles (renders nothing, not "empty"). */
  notes: NoteListEntry[] | undefined
  /** The active tag filter, for the empty state's wording. */
  tag: string | null
  /** The shared row selection (click/keyboard); rows read their selected state from it. */
  selection: ListSelection
  onOpen: (path: string, event?: ModClickEvent) => void
  /**
   * Hand the screen a way to scroll a row index into view — a virtualized
   * off-screen row isn't in the DOM, so the keyboard nav can't `scrollIntoView`
   * it; only the virtualizer's own `scrollToIndex` reaches an unmounted row.
   */
  registerScrollToIndex: (scrollToIndex: (index: number) => void) => void
  /**
   * Height in px of what scrolls above the table in the same scroller (a
   * folder page's subfolder cards), so the virtualizer places rows right.
   */
  startMargin?: number
  /** A folder page's subfolders, as the table's first rows. */
  folders?: readonly FolderTreeFolder[]
  /** Loose files listed among the notes, in the page's sort. */
  files?: readonly LooseFile[]
  /** Opens a loose file; required with `files`. */
  onOpenFile?: (path: string) => void
}

const NO_FOLDERS: readonly FolderTreeFolder[] = []
const NO_FILES: readonly LooseFile[] = []

/** One row of the table: a subfolder first, then notes and files in one order. */
type TableItem =
  | FolderItem<NoteListEntry>
  | { kind: 'folder'; path: string; folder: FolderTreeFolder }

const noteTitle = (note: NoteListEntry): string => note.title

/**
 * The All Notes table: a sticky header row over virtualized rows, a folder
 * page's subfolders first, then its notes and loose files in one order (a
 * file is a document of the folder like any note). The
 * list is uncapped: virtualization keeps a many-thousand-note graph as cheap as
 * a ten-note one, so there is no silent "first N" truncation.
 *
 * Returns a fragment so the list virtualizes against the screen's scroll
 * container (its parent) directly. The header is a leading sibling; `bufferSize`
 * is wide enough to absorb its height so the windowed range never falls short.
 */
export function AllNotesTable({
  notes,
  tag,
  selection,
  onOpen,
  registerScrollToIndex,
  startMargin = 0,
  folders = NO_FOLDERS,
  files = NO_FILES,
  onOpenFile,
}: AllNotesTableProps): ReactElement | null {
  // The same number the row's `h-(--row-height)` resolves to — the design
  // system's density scope and this map are held equal by a token test.
  // `?? default` rather than a bare index: this feeds the virtualizer's
  // `itemSize`, and falling back to the house height is a layout that looks
  // slightly wrong, where throwing is a blank screen.
  const density = useSettings().settings.uiDensity
  const rowHeight = DENSITY_ROW_HEIGHT[density] ?? DENSITY_ROW_HEIGHT.default
  const sort = useSettings().settings.allNotesSort
  const openedAt = useNoteOpensFor(sort)
  const items = useMemo<TableItem[]>(
    () => [
      ...folders.map((folder) => ({ kind: 'folder' as const, path: folder.path, folder })),
      ...mergeFolderItems(notes ?? [], files, sort, noteTitle, openedAt),
    ],
    [folders, notes, files, sort, openedAt],
  )
  // The keyboard walks notes only (files and folders aren't selectable);
  // map a note's index in `notes` to its row among everything listed.
  const itemIndexOfNote = useMemo(() => {
    const indexOfPath = new Map(items.map((item, index) => [item.path, index]))
    return (notes ?? []).map((note) => indexOfPath.get(note.path) ?? -1)
  }, [items, notes])
  const { clickSelect, isSelected } = selection
  const virtualizerRef = useRef<VirtualizerHandle>(null)
  const handleToggle = useCallback(
    (path: string, event: Pick<MouseEvent, 'shiftKey'>) =>
      clickSelect(
        path,
        event.shiftKey
          ? { metaKey: false, ctrlKey: false, shiftKey: true }
          : { metaKey: true, ctrlKey: false, shiftKey: false },
      ),
    [clickSelect],
  )

  useEffect(() => {
    registerScrollToIndex((index) => {
      const row = itemIndexOfNote[index] ?? -1
      if (row >= 0) {
        virtualizerRef.current?.scrollToIndex(row, { align: 'nearest' })
      }
    })
  }, [registerScrollToIndex, itemIndexOfNote])

  if (notes === undefined) {
    return null
  }
  return (
    <>
      <div className={cn(ALL_NOTES_GRID, TABLE_HEADER_CHROME)}>
        <span>Subject</span>
        <span>Snippet</span>
        <span className="text-right">Types</span>
        <span className="text-right">Updated</span>
      </div>
      {items.length === 0 ? (
        <EmptyState
          icon={Notes}
          title={tag === null ? 'No notes yet' : `No #${tag} notes yet`}
          description="Notes that belong here show up as soon as they exist."
        />
      ) : (
        <Virtualizer
          ref={virtualizerRef}
          as="ul"
          item="li"
          data={items}
          itemSize={rowHeight}
          bufferSize={10 * rowHeight}
          startMargin={startMargin}
        >
          {(item) =>
            item.kind === 'folder' ? (
              <FolderTableRow key={item.path} folder={item.folder} />
            ) : item.kind === 'file' ? (
              <FileTableRow key={item.path} file={item.file} onOpen={onOpenFile ?? onOpen} />
            ) : (
              <AllNotesRow
                key={item.path}
                note={item.note}
                selected={isSelected(item.path)}
                onSelect={clickSelect}
                onToggle={handleToggle}
                onOpen={onOpen}
              />
            )
          }
        </Virtualizer>
      )}
    </>
  )
}

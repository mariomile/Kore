import { useMemo, useState, type ReactElement, type ReactNode } from 'react'
import { Virtualizer } from 'virtua'
import { mergeFolderItems, sameNameFolderHints, type LooseFile } from '@kore/core'
import { useElementHeight } from '@/hooks/use-element-height'
import { toggleNotePinned } from '@/lib/note-pin'
import { NoteDeleteDialog } from '@/mobile/note-delete-dialog'
import type { MoveTarget } from '@/lib/folders/use-folder-operations'
import { MoveToDrawer } from '@/mobile/move-to-drawer'
import { FileRow } from '@/mobile/file-row'
import { NotePeek, type NotePeekTarget } from '@/mobile/note-peek'
import {
  NOTE_ROW_HEIGHT,
  noteRowTitle,
  SwipeableNoteRow,
  type NoteRowModel,
} from '@/mobile/swipeable-note-row'
import { useNoteOpensFor } from '@/lib/note-opens'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'

interface NoteRowListProps {
  rows: NoteRowModel[]
  onOpen: (path: string) => void
  /** Called after a swipe action successfully deletes a row. */
  onDeleted: (path: string) => void
  /** Content that scrolls above the rows (a folder page's title and cards). */
  leading?: ReactNode
  /** Loose files listed among the notes as rows, in the page's sort. */
  files?: readonly LooseFile[]
  /** Opens a loose file; required with `files`. */
  onOpenFile?: (path: string) => void
  /** The rows are search results in relevance order: keep it, files after. */
  ranked?: boolean
}

const NO_FILES: readonly LooseFile[] = []

/**
 * The All tab's virtualized note list: rows of title, first content line,
 * relative timestamp and a pin marker on pinned notes (a row with no content
 * line is one compact line; the virtualizer measures each) shared by
 * the plain list, the filtered feed, and search results — V1's one row shape.
 * Loose files sit among the notes in the page's sort, rows like them.
 */
export function NoteRowList({
  rows,
  onOpen,
  onDeleted,
  leading,
  files = NO_FILES,
  onOpenFile,
  ranked = false,
}: NoteRowListProps): ReactElement {
  const { graph } = useGraph()
  const sort = useSettings().settings.allNotesSort
  const openedAt = useNoteOpensFor(sort)
  const items = useMemo(
    () => mergeFolderItems(rows, files, ranked ? null : sort, noteRowTitle, openedAt),
    [rows, files, ranked, sort, openedAt],
  )
  // Two notes with one name read the same: their folder tells them apart.
  const folderHints = useMemo(
    () => sameNameFolderHints(rows.map((row) => ({ path: row.path, title: noteRowTitle(row) }))),
    [rows],
  )
  const [leadingHeight, setLeadingElement] = useElementHeight()
  const [revealedPath, setRevealedPath] = useState<string | null>(null)
  const [deletePath, setDeletePath] = useState<string | null>(null)
  const [moving, setMoving] = useState<MoveTarget | null>(null)
  const [peek, setPeek] = useState<NotePeekTarget | null>(null)

  const togglePin = (row: NoteRowModel): void => {
    if (graph !== null) {
      void toggleNotePinned(row.path, graph.generation).catch(() => {})
    }
  }

  return (
    <>
      <div
        className="min-h-0 flex-1 overflow-y-auto"
        // The chrome floats: the list runs the full screen and pads past the
        // glass header and tab bar, so rows scroll under both. Keyboard
        // avoidance is the shell root's job (it ends at the keyboard's top);
        // the bottom fallback only clears the home indicator while the tab
        // bar is hidden.
        style={{
          paddingTop: 'var(--mobile-header-height, 0px)',
          paddingBottom: 'var(--mobile-tab-bar-height, env(safe-area-inset-bottom))',
        }}
        onScroll={() => setRevealedPath(null)}
      >
        {leading === undefined ? null : <div ref={setLeadingElement}>{leading}</div>}
        <Virtualizer
          as="ul"
          item="li"
          data={items}
          itemSize={NOTE_ROW_HEIGHT}
          bufferSize={640}
          startMargin={leadingHeight}
        >
          {(item) => {
            if (item.kind === 'file') {
              return <FileRow key={item.path} file={item.file} onOpen={onOpenFile ?? onOpen} />
            }
            const row = item.note
            return (
              <SwipeableNoteRow
                key={row.path}
                row={row}
                folderHint={folderHints.get(row.path) ?? null}
                revealed={revealedPath === row.path}
                onReveal={() => setRevealedPath(row.path)}
                onClose={() => setRevealedPath(null)}
                onBeginInteraction={() =>
                  setRevealedPath((current) => (current === row.path ? current : null))
                }
                onOpen={() => onOpen(row.path)}
                onTogglePin={() => togglePin(row)}
                onMove={() => {
                  setRevealedPath(null)
                  setMoving({ kind: 'note', path: row.path })
                }}
                onDelete={() => {
                  setRevealedPath(null)
                  setDeletePath(row.path)
                }}
                onPeek={(anchorTop) => setPeek({ row, anchorTop })}
              />
            )
          }}
        </Virtualizer>
      </div>
      {deletePath !== null ? (
        <NoteDeleteDialog
          key={deletePath}
          path={deletePath}
          open
          onOpenChange={(open) => {
            if (!open) {
              setDeletePath(null)
            }
          }}
          onDeleted={() => onDeleted(deletePath)}
        />
      ) : null}
      {moving !== null ? <MoveToDrawer target={moving} onClose={() => setMoving(null)} /> : null}
      {peek !== null ? (
        <NotePeek
          key={peek.row.path}
          target={peek}
          onOpen={onOpen}
          onDismissed={() => setPeek(null)}
          onDeleted={onDeleted}
        />
      ) : null}
    </>
  )
}

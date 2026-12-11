import { memo, type ReactElement } from 'react'
import type { FolderTreeFolder, LooseFile } from '@kore/core'
import { ChevronRight, Folder } from '@/components/icons'
import { formatBytes } from '@/lib/format-bytes'
import { formatRecencyLabel } from '@/lib/dates'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'
import { ALL_NOTES_GRID } from './all-notes-row'
import { fileFolderLabel, FileThumb, fileStem, fileTypeLabel } from './folder-files'
import { folderCountLabel } from './folder-count-label'

/*
 * The rows the notes table lists beside its notes (all-notes-table.tsx): a
 * folder page's subfolders and the loose files among the notes, in the
 * table's columns and row height, so List means rows for everything. The
 * grid shows the same things as cards.
 */

const ROW_BUTTON_CLASS = cn(
  'h-(--row-height) w-full cursor-default text-left shadow-[var(--border-hairline)] transition-colors duration-100 hover:bg-surface-hover focus-visible:bg-surface-hover focus-visible:outline-none',
  ALL_NOTES_GRID,
)

/** A loose file as a row of the notes table: name, folder, type and size, when it changed. */
export const FileTableRow = memo(function FileTableRow({
  file,
  onOpen,
}: {
  file: LooseFile
  onOpen: (path: string) => void
}): ReactElement {
  const { settings } = useSettings()
  return (
    <button
      type="button"
      title={file.path}
      onClick={() => onOpen(file.path)}
      className={ROW_BUTTON_CLASS}
    >
      <span className="flex min-w-0 items-center gap-2.5">
        <FileThumb file={file} size="sm" />
        <span className="truncate text-[13px] font-medium text-text">{fileStem(file)}</span>
      </span>
      <span className="flex min-w-0 items-center gap-1.5 text-[13px] text-text-secondary">
        <Folder aria-hidden className="size-3.5 flex-none text-text-muted" />
        <span className="truncate">{fileFolderLabel(file)}</span>
      </span>
      <span className="truncate text-right text-[13px] tabular-nums text-text-secondary">
        {fileTypeLabel(file)} · {formatBytes(file.size)}
      </span>
      <span className="whitespace-nowrap text-right text-[13px] tabular-nums text-text-secondary">
        {file.modifiedMs > 0 ? formatRecencyLabel(file.modifiedMs, settings) : '—'}
      </span>
    </button>
  )
})

/**
 * A subfolder as a row of the notes table, the list view's counterpart of
 * the grid's folder card: its name, what it holds, and a chevron where the
 * date goes. Opens the subfolder's page.
 */
export const FolderTableRow = memo(function FolderTableRow({
  folder,
}: {
  folder: FolderTreeFolder
}): ReactElement {
  const { navigate } = useRouter()
  return (
    <button
      type="button"
      title={folder.path}
      onClick={() =>
        navigate({ kind: 'allNotes', filter: { kind: 'folder', folder: folder.path } })
      }
      className={ROW_BUTTON_CLASS}
    >
      <span className="flex min-w-0 items-center gap-2.5">
        <span className="flex size-6 flex-none items-center justify-center rounded-md bg-surface-hover">
          <Folder aria-hidden className="size-3.5 text-text-muted" />
        </span>
        <span className="truncate text-[13px] font-medium text-text">{folder.name}</span>
      </span>
      <span className="truncate text-[13px] tabular-nums text-text-secondary">
        {folderCountLabel(folder)}
      </span>
      <span />
      <span className="flex justify-end">
        <ChevronRight aria-hidden className="size-3.5 text-text-muted" />
      </span>
    </button>
  )
})

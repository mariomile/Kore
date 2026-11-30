import { memo, type ReactElement } from 'react'
import { Virtualizer } from 'virtua'
import { DENSITY_ROW_HEIGHT, type LooseFile } from '@kore/core'
import { Folder } from '@/components/icons'
import { formatBytes } from '@/lib/format-bytes'
import { formatRecencyLabel } from '@/lib/dates'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'
import { ALL_NOTES_GRID } from './all-notes-row'
import { fileFolderLabel, FileThumb, fileStem, fileTypeLabel } from './folder-files'
import { TABLE_HEADER_CHROME } from './table-chrome'

interface AllNotesFileTableProps {
  files: readonly LooseFile[]
  onOpen: (path: string) => void
  /** Height in px of what scrolls above the rows (a folder page's subfolder cards). */
  startMargin?: number
}

/**
 * What the File type filter lists in the list view: the vault's loose files
 * as rows of the notes table (same columns, same row height, virtualized the
 * same way), so List means a list whatever the filter. Name, the folder it
 * lives in, its type and size, when it changed. The grid deals them as cards
 * (all-notes-grid.tsx).
 */
export function AllNotesFileTable({
  files,
  onOpen,
  startMargin = 0,
}: AllNotesFileTableProps): ReactElement {
  const density = useSettings().settings.uiDensity
  const rowHeight = DENSITY_ROW_HEIGHT[density] ?? DENSITY_ROW_HEIGHT.default
  return (
    <>
      <div className={cn(ALL_NOTES_GRID, TABLE_HEADER_CHROME)}>
        <span>Name</span>
        <span>Folder</span>
        <span className="text-right">Type</span>
        <span className="text-right">Updated</span>
      </div>
      <Virtualizer
        as="ul"
        item="li"
        data={files}
        itemSize={rowHeight}
        bufferSize={10 * rowHeight}
        startMargin={startMargin}
      >
        {(file) => <FileTableRow key={file.path} file={file} onOpen={onOpen} />}
      </Virtualizer>
    </>
  )
}

const FileTableRow = memo(function FileTableRow({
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
      className={cn(
        'h-(--row-height) w-full cursor-default text-left shadow-[var(--border-hairline)] transition-colors duration-100 hover:bg-surface-hover focus-visible:bg-surface-hover focus-visible:outline-none',
        ALL_NOTES_GRID,
      )}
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

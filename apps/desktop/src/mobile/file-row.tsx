import { memo, type ReactElement } from 'react'
import type { LooseFile } from '@kore/core'
import {
  fileFolderLabel,
  FileThumb,
  fileStem,
  fileTypeLabel,
} from '@/components/all-notes/folder-files'
import { formatBytes } from '@/lib/format-bytes'
import { formatRecencyLabel } from '@/lib/dates'
import { NOTE_ROW_HEIGHT } from '@/mobile/swipeable-note-row'
import { useSettings } from '@/providers/settings-provider'

/**
 * A loose file as a row of the note list (same height, same title-over-detail
 * shape), led by its picture or its kind's icon; note-row-list.tsx lists it
 * among the notes. The grid deals files as cards (note-card-grid.tsx).
 */
export const FileRow = memo(function FileRow({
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
      onClick={() => onOpen(file.path)}
      className="flex w-full items-center gap-3 px-4 text-left transition-colors duration-100 active:bg-surface-hover"
      style={{ height: NOTE_ROW_HEIGHT }}
    >
      <FileThumb file={file} size="md" />
      <span className="flex min-w-0 flex-1 flex-col gap-0.5">
        <span className="flex w-full items-baseline gap-2">
          <span className="min-w-0 flex-1 truncate text-sm font-medium text-text">
            {fileStem(file)}
          </span>
          {file.modifiedMs > 0 ? (
            <span className="shrink-0 text-xs text-text-muted">
              {formatRecencyLabel(file.modifiedMs, settings)}
            </span>
          ) : null}
        </span>
        <span className="w-full truncate text-xs tabular-nums text-text-muted">
          {fileTypeLabel(file)} · {formatBytes(file.size)} · {fileFolderLabel(file)}
        </span>
      </span>
    </button>
  )
})

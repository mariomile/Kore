import { memo, type ReactElement } from 'react'
import { Virtualizer } from 'virtua'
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

interface FileRowListProps {
  files: readonly LooseFile[]
  onOpen: (path: string) => void
}

/**
 * What the File type badge lists in the list layout: the vault's loose files
 * as rows of the note list (same height, same title-over-detail shape,
 * virtualized the same way), each led by its picture or its kind's icon. The
 * grid layout deals them as cards (note-card-grid.tsx).
 */
export function FileRowList({ files, onOpen }: FileRowListProps): ReactElement {
  return (
    <div
      className="min-h-0 flex-1 overflow-y-auto"
      style={{
        paddingTop: 'var(--mobile-header-height, 0px)',
        paddingBottom: 'var(--mobile-tab-bar-height, env(safe-area-inset-bottom))',
      }}
    >
      <Virtualizer as="ul" item="li" data={files} itemSize={NOTE_ROW_HEIGHT} bufferSize={640}>
        {(file) => <FileRow key={file.path} file={file} onOpen={onOpen} />}
      </Virtualizer>
    </div>
  )
}

const FileRow = memo(function FileRow({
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

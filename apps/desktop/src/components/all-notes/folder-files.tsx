import { memo, useEffect, useState, type ReactElement } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  baseDisplayName,
  canvasDisplayName,
  htmlDisplayName,
  htmlPageUrl,
  looseFiles,
  looseFilesAffectedBy,
  subscribeIndexApplied,
  type LooseFile,
  type LooseFileKind,
} from '@kore/core'
import {
  Archive,
  Globe,
  Image,
  LayoutTemplate,
  Microphone,
  Note,
  Paperclip,
  Play,
  TableView,
  type Icon,
} from '@/components/icons'
import { HtmlPagePreview } from '@/components/html-file/html-page-preview'
import { previewThumbnailUrl } from '@/editor/preview-image-url'
import { useHtmlTitle } from '@/hooks/use-html-title'
import { usePassiveImageResolver } from '@/hooks/use-note-card-images'
import { formatBytes } from '@/lib/format-bytes'
import { cn } from '@/lib/utils'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'
import { GRID_CARD_BUTTON_CLASS, GRID_CARD_CLASS } from './grid-card-classes'

const NO_FILES: readonly LooseFile[] = []

function looseFilesQueryKey(
  root: string | undefined,
  folder: string,
  includeSubfolders: boolean,
): readonly unknown[] {
  return [INDEX_QUERY_SCOPE, root, 'loose-files', folder, includeSubfolders]
}

export const KIND_ICON: Readonly<Record<LooseFileKind, Icon>> = {
  image: Image,
  pdf: Note,
  html: Globe,
  document: Note,
  sheet: TableView,
  audio: Microphone,
  video: Play,
  archive: Archive,
  base: TableView,
  canvas: LayoutTemplate,
  other: Paperclip,
}

/**
 * The name a card leads with: a page's own title, a base or canvas by its
 * name alone (its kind is in the line under it), any other file by its full
 * file name.
 */
function cardName(file: LooseFile, pageTitle: string | null | undefined): string {
  switch (file.kind) {
    case 'html':
      return pageTitle ?? htmlDisplayName(file.path)
    case 'base':
      return baseDisplayName(file.path)
    case 'canvas':
      return canvasDisplayName(file.path)
    default:
      return file.name
  }
}

/** What kind of file it is, in words: Base, Canvas, else its extension. */
export function fileTypeLabel(file: LooseFile): string {
  switch (file.kind) {
    case 'base':
      return 'Base'
    case 'canvas':
      return 'Canvas'
    default:
      return file.extension === '' ? 'File' : file.extension.toUpperCase()
  }
}

/** The file's name without its extension, which its type line carries. */
export function fileStem(file: LooseFile): string {
  return file.extension === '' ? file.name : file.name.slice(0, -(file.extension.length + 1))
}

/** The folder a file sits in, `/`-joined; the vault's root reads as itself. */
export function fileFolderLabel(file: LooseFile): string {
  const slash = file.path.lastIndexOf('/')
  return slash === -1 ? 'Vault' : file.path.slice(0, slash)
}

/** The kind a card names under its title: a page, its file name. */
function cardType(file: LooseFile): string {
  return file.kind === 'html' ? file.name : fileTypeLabel(file)
}

/**
 * A folder's loose files (images, PDFs, pages, documents no note
 * references), newest first, kept fresh as files come and go. `''` is the
 * whole vault; `null` asks for none.
 */
export function useFolderLooseFiles(
  folder: string | null,
  includeSubfolders: boolean,
): readonly LooseFile[] {
  return useLooseFilesQuery(folder, includeSubfolders).files
}

/** {@link useFolderLooseFiles}, plus whether the first read is still running. */
export function useLooseFilesQuery(
  folder: string | null,
  includeSubfolders: boolean,
): { files: readonly LooseFile[]; loading: boolean } {
  const { graph } = useGraph()
  const generation = graph?.generation
  const root = graph?.root
  const enabled = generation !== undefined && folder !== null
  const { data: files = NO_FILES, isPending } = useQuery({
    queryKey: looseFilesQueryKey(root, folder ?? '', includeSubfolders),
    queryFn: () => looseFiles(folder ?? '', includeSubfolders, generation),
    enabled,
  })
  // The index queries refresh when notes change; a file added, changed or
  // removed here changes no note, so the files listen for it themselves.
  const queryClient = useQueryClient()
  useEffect(() => {
    if (folder === null) {
      return
    }
    return subscribeIndexApplied((changes, appliedGeneration) => {
      if (
        appliedGeneration === generation &&
        looseFilesAffectedBy(changes, folder, includeSubfolders)
      ) {
        void queryClient.invalidateQueries({
          queryKey: looseFilesQueryKey(root, folder, includeSubfolders),
          exact: true,
        })
      }
    })
  }, [queryClient, root, generation, folder, includeSubfolders])
  return folder === null
    ? { files: NO_FILES, loading: false }
    : { files, loading: enabled && isPending }
}

/**
 * A loose file's picture, as a cached thumbnail: an image shows itself, a
 * PDF its first page (drawn by the asset protocol). One that fails (a
 * format the webview can't draw, a file gone since the catalog listed it)
 * reports it, and the file falls back to its icon.
 */
export function useFilePicture(file: LooseFile): {
  picture: string | undefined
  showPicture: boolean
  onPictureError: () => void
} {
  const resolve = usePassiveImageResolver()
  const url = file.kind === 'image' || file.kind === 'pdf' ? resolve(file.path) : null
  const picture = url === null ? undefined : previewThumbnailUrl(url)
  const [failed, setFailed] = useState<string | null>(null)
  return {
    picture,
    showPicture: picture !== undefined && failed !== picture,
    onPictureError: () => setFailed(picture ?? null),
  }
}

/** The two sizes a row leads with: a table row's, a folder or phone row's. */
const THUMB_CLASS = {
  sm: { box: 'size-6 rounded-md', icon: 'size-3.5' },
  md: { box: 'size-10 rounded-lg', icon: 'size-5' },
} as const

/**
 * A file's small square at the head of a row: its picture (an image, a
 * PDF's first page) when it has one, else its kind's icon.
 */
export function FileThumb({
  file,
  size,
}: {
  file: LooseFile
  size: keyof typeof THUMB_CLASS
}): ReactElement {
  const { picture, showPicture, onPictureError } = useFilePicture(file)
  const KindIcon = KIND_ICON[file.kind]
  return (
    <span
      aria-hidden
      className={cn(
        'flex flex-none items-center justify-center overflow-hidden bg-surface-hover',
        THUMB_CLASS[size].box,
      )}
    >
      {showPicture ? (
        <img
          src={picture}
          alt=""
          loading="lazy"
          decoding="async"
          draggable={false}
          onError={onPictureError}
          className={cn('size-full object-cover', file.kind === 'pdf' && 'object-top')}
        />
      ) : (
        <KindIcon className={cn('text-text-muted', THUMB_CLASS[size].icon)} />
      )}
    </span>
  )
}

interface FileCardProps {
  file: LooseFile
  onOpen: (path: string) => void
}

/**
 * One loose file as a card: a picture shows itself, an HTML page its own
 * title, any other file its icon (its type is in the line under the name).
 * A card opens the file in Kore's own viewer, or the app the OS picks for it.
 */
export const FileCard = memo(function FileCard({ file, onOpen }: FileCardProps): ReactElement {
  const { graph } = useGraph()
  const generation = graph?.generation
  const { picture, showPicture, onPictureError } = useFilePicture(file)
  const pageUrl =
    file.kind === 'html' && generation !== undefined ? htmlPageUrl(generation, file.path) : null
  const pageTitle = useHtmlTitle(pageUrl, file.modifiedMs)
  // A page leads with the title its reader sees and a base or canvas with
  // its name; what the file is goes under it.
  const name = cardName(file, pageTitle)
  const meta = `${cardType(file)} · ${formatBytes(file.size)}`
  const KindIcon = KIND_ICON[file.kind]
  return (
    <div className={GRID_CARD_CLASS}>
      <button
        type="button"
        aria-label={`${name}, ${meta}`}
        onClick={() => onOpen(file.path)}
        className={GRID_CARD_BUTTON_CLASS}
      />
      <div
        aria-hidden
        data-testid="file-card-cover"
        className={cn(
          'flex aspect-[16/10] w-full items-center justify-center overflow-hidden',
          // A picture fills the cover; a file without one is its icon on the card itself.
          (showPicture || pageUrl !== null) && 'bg-surface-hover',
        )}
      >
        {showPicture ? (
          <img
            src={picture}
            alt=""
            loading="lazy"
            decoding="async"
            draggable={false}
            onError={onPictureError}
            // A page reads from its top: a PDF shows its heading, not its middle.
            className={cn('size-full object-cover', file.kind === 'pdf' && 'object-top')}
          />
        ) : pageUrl !== null ? (
          <HtmlPagePreview
            url={pageUrl}
            fallback={<KindIcon className="size-10 text-text-muted" />}
          />
        ) : (
          <KindIcon className="size-10 text-text-muted" />
        )}
      </div>
      <div className="flex min-w-0 flex-col gap-0.5 px-4 py-3">
        <span className="truncate text-sm font-semibold text-text" title={name}>
          {name}
        </span>
        <span className="text-2xs tabular-nums text-text-secondary">{meta}</span>
      </div>
    </div>
  )
})

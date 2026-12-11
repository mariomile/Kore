import {
  memo,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactElement,
  type ReactNode,
} from 'react'
import { mergeFolderItems, type LooseFile } from '@kore/core'
import { FileCard } from '@/components/all-notes/folder-files'
import { NoteCardPicture } from '@/components/all-notes/note-card-picture'
import { NoteCardPreview } from '@/components/all-notes/note-card-preview'
import { Pin } from '@/components/icons'
import { noImageUrl, useFirstImages, usePassiveImageResolver } from '@/hooks/use-note-card-images'
import { formatRecencyLabel } from '@/lib/dates'
import { dealIntoColumns } from '@/lib/deal-columns'
import { cn } from '@/lib/utils'
import { CardPreviewSlot } from '@/components/all-notes/card-preview-slot'
import { GRID_CARD_SURFACE_CLASS } from '@/components/all-notes/grid-card-classes'
import { HighlightedText } from '@/mobile/highlighted-text'
import { NotePeek, type NotePeekTarget } from '@/mobile/note-peek'
import { useLongPress } from '@/mobile/use-long-press'
import { noteRowTitle, type NoteRowModel } from '@/mobile/swipeable-note-row'
import { useSettings } from '@/providers/settings-provider'
import { useNoteOpensFor } from '@/lib/note-opens'

interface NoteCardGridProps {
  rows: NoteRowModel[]
  onOpen: (path: string) => void
  /** Content that scrolls above the cards (a folder page's title and cards). */
  leading?: ReactNode
  /** Loose files dealt among the notes as cards, in the page's sort, as the Mac grid does. */
  files?: readonly LooseFile[]
  /** Opens a loose file; required with `files`. */
  onOpenFile?: (path: string) => void
  /** The rows are search results in relevance order: keep it, files after. */
  ranked?: boolean
  /** Called after a held card's Delete moved its note to the trash. */
  onDeleted?: (path: string) => void
}

const NO_FILES: readonly LooseFile[] = []

/** How many cards mount at once; scrolling near the end reveals the next batch. */
const GRID_CHUNK = 120

/**
 * The All tab's masonry card grid: the same rows as {@link NoteRowList}, as
 * preview cards dealt row by row into two columns (lib/deal-columns.ts). A reading layout — cards open on
 * tap; pin and delete stay with the swipeable list. Chunks the mount the
 * same way desktop's All Notes grid does so a large graph never paints every
 * card at once. A note's first image tops its card: one indexed query per
 * mounted chunk names it. The body is desktop's live preview (a table is a
 * table, a tag a chip), read and rendered only once scrolling rests; the
 * indexed snippet stands in until then. A card on screen never changes
 * height (see `card-preview-slot.tsx`), so the grid never moves under the
 * reader.
 */
export function NoteCardGrid({
  rows,
  onOpen,
  leading,
  files = NO_FILES,
  onOpenFile,
  ranked = false,
  onDeleted,
}: NoteCardGridProps): ReactElement {
  const { settings } = useSettings()
  const openedAt = useNoteOpensFor(settings.allNotesSort)
  const [visibleCount, setVisibleCount] = useState(GRID_CHUNK)
  const sentinelRef = useRef<HTMLDivElement | null>(null)
  // Files and notes share one order: the page's sort.
  const items = useMemo(
    () =>
      mergeFolderItems(rows, files, ranked ? null : settings.allNotesSort, noteRowTitle, openedAt),
    [rows, files, ranked, settings.allNotesSort, openedAt],
  )
  const hasMore = items.length > visibleCount
  const mountedItems = items.slice(0, visibleCount)
  const firstImages = useFirstImages(
    mountedItems.flatMap((item) => (item.kind === 'note' ? [item.path] : [])),
  )
  const resolveImageUrl = usePassiveImageResolver()
  // The screen passes a fresh onOpen each render; a stable one lets the
  // memoized cards skip re-rendering when only the thumbnails arrive.
  const onOpenRef = useRef(onOpen)
  onOpenRef.current = onOpen
  const openPath = useCallback((path: string) => onOpenRef.current(path), [])
  const onOpenFileRef = useRef(onOpenFile)
  onOpenFileRef.current = onOpenFile
  const openFile = useCallback((path: string) => onOpenFileRef.current?.(path), [])
  const [peek, setPeek] = useState<NotePeekTarget | null>(null)
  const peekCard = useCallback(
    (row: NoteRowModel, anchorTop: number) => setPeek({ row, anchorTop }),
    [setPeek],
  )

  useEffect(() => {
    const sentinel = sentinelRef.current
    if (!hasMore || sentinel === null) {
      return
    }
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some((entry) => entry.isIntersecting)) {
          setVisibleCount((count) => count + GRID_CHUNK)
        }
      },
      { rootMargin: '600px' },
    )
    observer.observe(sentinel)
    return () => {
      observer.disconnect()
    }
  }, [hasMore, visibleCount])

  return (
    <div
      // The cards' previews are prepared against this scroller (use-near-viewport.ts).
      data-near-viewport-scroller
      className="min-h-0 flex-1 overflow-y-auto"
      style={{
        paddingTop: 'var(--mobile-header-height, 0px)',
        paddingBottom: 'var(--mobile-tab-bar-height, env(safe-area-inset-bottom))',
      }}
    >
      {leading}
      <div data-testid="all-notes-grid" className="flex items-start gap-3 px-4 py-4">
        {dealIntoColumns(mountedItems, GRID_COLUMNS).map((column, columnIndex) => (
          <div key={columnIndex} className="flex min-w-0 flex-1 flex-col">
            {column.map((item) =>
              item.kind === 'file' ? (
                <div key={item.path} className="pb-3">
                  <FileCard file={item.file} onOpen={openFile} />
                </div>
              ) : (
                <NoteCard
                  key={item.path}
                  row={item.note}
                  imageUrl={firstImages.get(item.path)}
                  resolveImageUrl={resolveImageUrl}
                  recency={
                    item.note.mtime > 0 ? formatRecencyLabel(item.note.mtime, settings) : '—'
                  }
                  onOpen={openPath}
                  onPeek={peekCard}
                />
              ),
            )}
          </div>
        ))}
      </div>
      {hasMore ? <div ref={sentinelRef} aria-hidden className="h-px" /> : null}
      {peek !== null ? (
        <NotePeek
          key={peek.row.path}
          target={peek}
          onOpen={openPath}
          onDismissed={() => setPeek(null)}
          onDeleted={onDeleted}
        />
      ) : null}
    </div>
  )
}

interface NoteCardProps {
  row: NoteRowModel
  imageUrl: string | undefined
  resolveImageUrl: (src: string) => string | null
  recency: string
  onOpen: (path: string) => void
  /** Hold the card: lift the note into its peek, from the card's top edge. */
  onPeek: (row: NoteRowModel, anchorTop: number) => void
}

/**
 * How far from the screen a card's preview is prepared: about a screen and
 * a half, so an ordinary flick lands on cards that already have their own
 * height (see `card-preview-slot.tsx`).
 */
const PREPARE_MARGIN = '1200px'

/**
 * How much of a note a card half a phone wide can show: about eight lines
 * of some twenty-five characters, with room for markup.
 */
const SOURCE_BUDGET = 400

/** The grid's column count: two cards side by side on a phone. */
const GRID_COLUMNS = 2

/** One grid card; memoized so a thumbnail arriving re-renders only its card. */
const NoteCard = memo(function NoteCard({
  row,
  imageUrl,
  resolveImageUrl,
  recency,
  onOpen,
  onPeek,
}: NoteCardProps): ReactElement {
  const title = row.titleSegments.map((segment) => segment.text).join('')
  // A search hit shows where it matched; otherwise the card shows the note.
  const isSearchHit = row.snippet.some((segment) => segment.highlighted)
  const snippet = row.snippet.map((segment) => segment.text).join('')
  const hold = useLongPress<HTMLButtonElement>((button) => {
    // The button covers the card, so its top is the card's.
    onPeek(row, button.getBoundingClientRect().top)
  })
  return (
    <div className="pb-3">
      {/* The button covers the card instead of wrapping it: WebKit does not
          clip a box of definite height inside a <button>, and the preview
          keeps one. */}
      <div
        data-note-path={row.path}
        className={cn(
          'relative overflow-hidden rounded-xl has-[button:active]:bg-surface-hover',
          GRID_CARD_SURFACE_CLASS,
          // Hidden until its preview's height is kept (card-preview-slot.tsx).
          'transition-opacity duration-100 has-[[data-preview-pending]]:opacity-0',
        )}
      >
        <button
          type="button"
          aria-label={title}
          {...hold.handlers}
          onClick={() => {
            if (!hold.consumeClick()) {
              onOpen(row.path)
            }
          }}
          // The card clips its picture, so the focus ring is drawn inside.
          className="kore-card-button absolute inset-0 z-[1] rounded-xl"
        />
        {imageUrl !== undefined ? <NoteCardPicture src={imageUrl} /> : null}
        <div className="p-3">
          <div className="flex items-start justify-between gap-2">
            <h2 className="line-clamp-3 min-w-0 text-[13px] font-semibold leading-snug text-text [overflow-wrap:anywhere]">
              <HighlightedText segments={row.titleSegments} />
            </h2>
            {row.isPinned ? (
              <Pin aria-label="Pinned" className="mt-0.5 size-3 shrink-0 text-text-muted" />
            ) : null}
          </div>
          {row.propertyLine !== undefined ? (
            <p className="mt-1.5 line-clamp-2 text-xs font-medium text-text-secondary">
              {row.propertyLine}
            </p>
          ) : null}
          {isSearchHit ? (
            <p className="mt-2 line-clamp-4 text-xs leading-relaxed text-text-secondary [overflow-wrap:anywhere]">
              <HighlightedText segments={row.snippet} />
            </p>
          ) : snippet === '' ? null : (
            <CardPreviewSlot heightKey={`${row.path}\n${row.mtime}`} className="mt-2 max-h-44">
              {({ arrived, onSettled }) => (
                <NoteCardPreview
                  path={row.path}
                  mtime={row.mtime}
                  snippet={snippet}
                  resolveImageUrl={imageUrl !== undefined ? noImageUrl : resolveImageUrl}
                  waitForScrollRest
                  nearMargin={PREPARE_MARGIN}
                  sourceBudget={SOURCE_BUDGET}
                  urgent={arrived}
                  onSettled={onSettled}
                  className={cn(
                    'kore-card-preview-compact max-h-44',
                    // The card's own thumbnail already shows the note's image.
                    imageUrl !== undefined && 'kore-card-preview-pictured',
                  )}
                />
              )}
            </CardPreviewSlot>
          )}
          <div className="mt-3 text-2xs text-text-muted">{recency}</div>
        </div>
      </div>
    </div>
  )
})

import { memo, useState, type ReactElement } from 'react'
import { displayNoteTitle, type FolderPeekNote, type FolderTreeFolder } from '@kore/core'
import { cn } from '@/lib/utils'
import { formatRecencyLabel } from '@/lib/dates'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'
import { folderCountLabel } from './folder-count-label'
import { GRID_CARD_BUTTON_CLASS } from './grid-card-classes'

interface FolderCardProps {
  folder: FolderTreeFolder
  /** The folder's newest notes, newest first; the first one stands in front. */
  peek: readonly FolderPeekNote[] | undefined
  pictures: ReadonlyMap<string, string>
  /** The phone's half-width card: a shorter pocket, no date. */
  compact: boolean
}

/**
 * The deck by depth, front first: the newest note stands in front, and the
 * sheets behind show only their top edge, narrower and fainter, and lift a
 * little less on hover.
 */
const SHEET_BY_DEPTH = [
  'z-3 inset-x-0 top-3.5 group-hover:-translate-y-2.5',
  'z-2 inset-x-[7%] top-[7px] opacity-85 group-hover:-translate-y-2',
  'z-1 inset-x-[14%] top-0 opacity-60 group-hover:-translate-y-1.5',
] as const

/**
 * A subfolder as a folder: a back panel with its tab, the folder's newest
 * notes peeking out of it as a deck of sheets (the newest in front, its
 * title and first lines or its picture), and the pocket in front with what
 * the folder holds, its name and when it last changed. A card opens that
 * subfolder's own page; hovering lifts the deck.
 */
export const FolderCard = memo(function FolderCard({
  folder,
  peek,
  pictures,
  compact,
}: FolderCardProps): ReactElement {
  const { navigate } = useRouter()
  const { settings } = useSettings()
  const sheets = (peek ?? []).slice(0, SHEET_BY_DEPTH.length)
  const newest = sheets[0]
  return (
    <div className={cn('group relative', compact ? 'h-37' : 'h-46')}>
      <button
        type="button"
        aria-label={`${folder.name}, ${folderCountLabel(folder)}`}
        onClick={() =>
          navigate({
            kind: 'allNotes',
            filter: { kind: 'folder', folder: folder.path },
          })
        }
        className={cn(GRID_CARD_BUTTON_CLASS, 'z-10')}
      />
      <div aria-hidden className="absolute inset-x-0 bottom-0 top-3.5 rounded-2xl bg-folder-back">
        {/* The tab, and the curve where it meets the panel. */}
        <span className="absolute -top-3 left-0 h-6 w-2/5 rounded-t-[11px] bg-inherit" />
        <span className="absolute -top-2.5 left-2/5 size-2.5 bg-[radial-gradient(circle_at_100%_0,transparent_9.5px,var(--folder-back)_10px)]" />
      </div>
      <div
        aria-hidden
        data-testid="folder-card-peek"
        // `isolate`: the sheets stack among themselves, all under the pocket.
        className={cn('absolute isolate', compact ? 'inset-x-3.5 top-6.5' : 'inset-x-4 top-7')}
      >
        {sheets.map((note, depth) => (
          <div
            key={note.path}
            className={cn(
              'absolute overflow-hidden rounded-[10px] bg-folder-paper shadow-sm transition-transform duration-200 ease-swift motion-reduce:transition-none',
              compact ? 'h-19 px-2.5 pt-2' : 'h-22 px-3 pt-2.5',
              SHEET_BY_DEPTH[depth],
            )}
          >
            {depth === 0 ? (
              <SheetFace note={note} picture={pictures.get(note.path)} compact={compact} />
            ) : null}
          </div>
        ))}
      </div>
      <div
        className={cn(
          'absolute inset-x-0 bottom-0 z-[1] flex flex-col justify-end gap-0.5 bg-folder-front shadow-(--folder-pocket-shadow) in-data-[card-ground=page]:bg-folder-front-on-page',
          compact ? 'h-14.5 rounded-[18px] px-3.5 pb-3' : 'h-17.5 rounded-2xl px-4 pb-3.5',
        )}
      >
        <span className="truncate text-2xs tabular-nums text-text-muted">
          {folderCountLabel(folder)}
        </span>
        <span className="flex min-w-0 items-baseline gap-2.5">
          <span className="min-w-0 flex-1 truncate text-sm font-semibold text-text">
            {folder.name}
          </span>
          {compact || newest === undefined || newest.mtime <= 0 ? null : (
            <span className="flex-none text-2xs tabular-nums text-text-secondary">
              {formatRecencyLabel(newest.mtime, settings)}
            </span>
          )}
        </span>
      </div>
    </div>
  )
})

/** The front sheet's face: the note's picture above its title, else title and first lines. */
function SheetFace({
  note,
  picture,
  compact,
}: {
  note: FolderPeekNote
  picture: string | undefined
  compact: boolean
}): ReactElement {
  // A thumbnail that fails (the file went away since the index named it)
  // falls back to the text, like a note without a picture.
  const [failed, setFailed] = useState<string | null>(null)
  const showPicture = picture !== undefined && failed !== picture
  return (
    <>
      {showPicture ? (
        <img
          src={picture}
          alt=""
          loading="lazy"
          decoding="async"
          draggable={false}
          onError={() => setFailed(picture)}
          className={cn(
            'w-full rounded-md object-cover',
            compact ? '-mt-0.5 mb-1.5 h-5.5' : '-mt-1 mb-2 h-8.5',
          )}
        />
      ) : null}
      <p className="truncate text-2xs font-semibold leading-snug text-text">
        {displayNoteTitle(note.title)}
      </p>
      {showPicture || note.snippet === '' ? null : (
        <p
          className={cn(
            'mt-0.5 text-2xs leading-snug text-text-secondary [overflow-wrap:anywhere]',
            compact ? 'line-clamp-1' : 'line-clamp-2',
          )}
        >
          {note.snippet}
        </p>
      )}
    </>
  )
}

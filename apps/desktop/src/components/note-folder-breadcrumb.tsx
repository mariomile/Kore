import { Fragment, type ReactElement } from 'react'
import { foldCrumbs, noteFolderCrumbs } from '@kore/core'
import { COVER_GLASS_CLASS } from '@/components/notes/note-cover'
import { cn } from '@/lib/utils'
import { useRouter } from '@/routing/router'

interface NoteFolderBreadcrumbProps {
  /** Graph-relative path of the open note. */
  path: string
  /** Additional classes applied to the nav. */
  className?: string | undefined
  /**
   * Drawn over the note's cover: a frosted pill in place of the plain row,
   * so the path stays legible on any image.
   */
  onCover?: boolean
  /**
   * Show only the nearest folders, dropping the rest without an ellipsis:
   * the iPhone bar keeps `Readwise / Articles` between its buttons.
   */
  nearest?: number
}

/**
 * The quiet `/` between two folders of a path, shared by the note
 * breadcrumb and the folder page title so both read the same.
 */
export function CrumbSlash(): ReactElement {
  return (
    <li aria-hidden className="flex flex-none items-center px-0.5 text-text-muted/50">
      /
    </li>
  )
}

/** Past this many folders the middle ones fold into an ellipsis. */
const MAX_VISIBLE_CRUMBS = 3

const CRUMB_CLASS =
  "relative flex max-w-[12rem] min-w-0 items-center gap-1 px-1.5 py-0.5 text-left transition-colors after:absolute after:-inset-y-2.5 after:inset-x-0 after:content-[''] hover:bg-surface-hover hover:text-text focus-visible:bg-surface-hover focus-visible:text-text focus-visible:outline-none"

/**
 * Where the note lives: `Active / Projects`, quiet text over the title on
 * the Mac and in the empty middle of the iPhone bar. Kore organizes with
 * folders and tags only (Mario, 2026-11-22), so this is the folder path and
 * nothing else; each crumb opens that folder (the folder page on the Mac,
 * the folder screen on iPhone). No folder glyph and no trailing separator
 * (Mario, 2026-12-06: lighter, less noise). A deep path keeps the first
 * folder and the last two, with the rest folded into `…`. Renders nothing at
 * the vault root or in Kore's own `notes/`.
 */
export function NoteFolderBreadcrumb({
  path,
  className,
  onCover = false,
  nearest,
}: NoteFolderBreadcrumbProps): ReactElement | null {
  const { navigate } = useRouter()
  const crumbs = noteFolderCrumbs(path)
  if (crumbs.length === 0) {
    return null
  }

  const visible =
    nearest === undefined ? foldCrumbs(crumbs, MAX_VISIBLE_CRUMBS) : crumbs.slice(-nearest)
  const fullPath = crumbs.at(-1)!.path

  return (
    <nav
      aria-label="Folder"
      className={cn(
        'text-xs',
        onCover ? cn('inline-flex rounded-full p-0.5', COVER_GLASS_CLASS) : '-ml-1.5 mb-1.5',
        className,
      )}
    >
      <ol
        className={cn(
          'flex min-w-0 items-center',
          onCover ? 'text-text-secondary' : 'text-text-muted',
        )}
      >
        {visible.map((crumb, index) => (
          <Fragment key={crumb?.path ?? 'folded'}>
            <li className="flex min-w-0 items-center">
              {crumb === null ? (
                <span title={fullPath} className="px-1">
                  …
                </span>
              ) : (
                <button
                  type="button"
                  title={crumb.path}
                  onClick={() => {
                    navigate({ kind: 'allNotes', filter: { kind: 'folder', folder: crumb.path } })
                  }}
                  className={cn(CRUMB_CLASS, onCover ? 'rounded-full' : 'rounded-md')}
                >
                  <span className="truncate">{crumb.name}</span>
                </button>
              )}
            </li>
            {index < visible.length - 1 ? <CrumbSlash /> : null}
          </Fragment>
        ))}
      </ol>
    </nav>
  )
}

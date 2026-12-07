import { Fragment, type ReactElement, type ReactNode } from 'react'
import { folderDisplayName, folderParentCrumbs, foldCrumbs } from '@kore/core'
import { CrumbSlash } from '@/components/note-folder-breadcrumb'
import { cn } from '@/lib/utils'
import { useRouter } from '@/routing/router'

/** Past this many parents the middle ones fold into an ellipsis. */
const MAX_VISIBLE_PARENTS = 2

interface FolderPathTitleProps {
  /** Graph-relative folder path, the page's identity. */
  folder: string
  /** The heading, when it isn't the folder's own name (iPhone's top level). */
  name?: string
  /** Layout extras from the screen, and the iPhone bar's larger type size. */
  className?: string
  /**
   * Show only the nearest parents, dropping the rest without an ellipsis:
   * the iPhone bar keeps `Readwise / Articles` beside its back button.
   */
  nearest?: number
  /** Shown after the folder's name, on the same line (the iPhone count). */
  trailing?: ReactNode
}

/**
 * A folder page's location as one line: `Input / Readwise / Articles`. It is
 * the page's bar title, not a block of its own (Mario, 2026-12-06: the big
 * path with an icon "prende troppo spazio"), so it sits at the bar size on
 * the same row as the page's controls and never wraps. No folder glyph: the
 * place already says it is a folder. Only tone and weight tell the parts
 * apart: parents muted and each opening its own folder page, a quiet `/`
 * between, the current folder in full ink and semibold as the heading. A
 * deep path keeps the first parent and the nearest, folding the rest into
 * `…`, and the folder's own name keeps its room before any parent does.
 * Shared by the Mac header and the iPhone folder bar.
 */
export function FolderPathTitle({
  folder,
  name = folderDisplayName(folder),
  className,
  trailing,
  nearest,
}: FolderPathTitleProps): ReactElement {
  const { navigate } = useRouter()
  const allParents = folderParentCrumbs(folder)
  const parents =
    nearest === undefined ? foldCrumbs(allParents, MAX_VISIBLE_PARENTS) : allParents.slice(-nearest)

  return (
    <div
      className={cn(
        'flex min-w-0 items-center gap-1.5 text-[15px] leading-5 tracking-tight',
        className,
      )}
    >
      {parents.length > 0 ? (
        <nav aria-label="Parent folders" className="flex min-w-0 shrink items-center">
          <ol className="flex min-w-0 items-center gap-1">
            {parents.map((crumb) => (
              <Fragment key={crumb?.path ?? 'folded'}>
                <li
                  className={cn(
                    'flex items-center',
                    crumb === null ? 'flex-none' : 'min-w-[1.5em] shrink',
                  )}
                >
                  {crumb === null ? (
                    <span title={folder} className="text-text-muted">
                      …
                    </span>
                  ) : (
                    <button
                      type="button"
                      title={crumb.path}
                      onClick={() => {
                        navigate({
                          kind: 'allNotes',
                          filter: { kind: 'folder', folder: crumb.path },
                        })
                      }}
                      className="relative max-w-[14rem] min-w-0 truncate text-text-muted transition-colors duration-150 after:absolute after:-inset-y-3 after:inset-x-0 after:content-[''] hover:text-text-secondary focus-visible:text-text-secondary focus-visible:outline-none"
                    >
                      {crumb.name}
                    </button>
                  )}
                </li>
                <CrumbSlash />
              </Fragment>
            ))}
          </ol>
        </nav>
      ) : null}
      <h1 className="max-w-[70%] min-w-0 flex-none truncate font-semibold text-text">{name}</h1>
      {trailing}
    </div>
  )
}

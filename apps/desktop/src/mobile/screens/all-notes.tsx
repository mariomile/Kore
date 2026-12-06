import { useDeferredValue, useId, useMemo, useRef, useState, type ReactElement } from 'react'
import { useQuery } from '@tanstack/react-query'
import { Note, SearchOff, SortVertical } from '@/components/icons'
import {
  fileKindShowsNotes,
  foldTag,
  pagesBesideNotes,
  listNoteTags,
  sortLooseFiles,
  sortNoteList,
  type AllNotesSort,
  type NoteTagFacet,
} from '@kore/core'
import { useLooseFilesQuery } from '@/components/all-notes/folder-files'
import { FolderFilesSection } from '@/components/all-notes/folder-files-section'
import { FileRowList } from '@/mobile/file-row-list'
import { Button } from '@/components/ui/button'
import { Spinner } from '@/components/ui/spinner'
import { cn } from '@/lib/utils'
import { useAssetPersistence } from '@/editor/use-asset-persistence'
import { useAssetOpener } from '@/hooks/use-asset-opener'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { allNotesTagsQueryKey } from '@/lib/notes/all-notes-query'
import { haptic } from '@/lib/haptics'
import { LayoutToggle, type NotesLayout } from '@/mobile/layout-toggle'
import { NoteCardGrid } from '@/mobile/note-card-grid'
import { FilterBar } from '@/mobile/search-filters/filter-bar'
import {
  buildAllNotesSearch,
  filesForFilters,
  pendingTagToken,
  type AllNotesFilters,
  withFilterChange,
} from '@/mobile/search-filters/filter-state'
import { NoteRowList } from '@/mobile/note-row-list'
import type { NoteRowModel } from '@/mobile/swipeable-note-row'
import { SearchInput } from '@/mobile/search-input'
import { rowForHit, useNoteSearchFeed } from '@/mobile/note-search-feed'
import { useArrivalFocus } from '@/mobile/use-arrival-focus'
import { AllNotesSortDrawer, allNotesSortSummary } from '@/mobile/all-notes-sort-drawer'
import { useNoteOpensFor } from '@/lib/note-opens'
import { useBarHeightVar } from '@/mobile/use-bar-height'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'

/** The tags matching a half-typed `#…` token, by folded-substring match. */
export function matchingTagFacets(facets: NoteTagFacet[], partial: string): NoteTagFacet[] {
  const needle = foldTag(partial)
  return facets.filter((facet) => foldTag(facet.tag).includes(needle))
}

const NO_ROWS: NoteRowModel[] = []
/** Rows of PDFs and HTML pages above the notes before "Show all", as on a folder page. */
const PAGE_ROWS = 3

interface MobileAllNotesProps {
  /** The live search text — lifted to the shell so it survives navigation. */
  query: string
  onQueryChange: (query: string) => void
  /** The badge filters — lifted to the shell so they survive navigation. */
  filters: AllNotesFilters
  onFiltersChange: (filters: AllNotesFilters) => void
}

/**
 * The All tab (Plan 19, V1 parity): a virtualized fixed-row note list *or*
 * a masonry card grid (the same `allNotesView` preference as desktop), with an
 * embedded search bar and AND-composed filter badges. Everything is one
 * search path ({@link buildAllNotesSearch} → `searchWithFilters`, run per
 * {@link searchPlanFor}): the plain list is the empty query's recall feed
 * (notes only, pinned first, uncapped), badges and typed tokens narrow it,
 * and free text switches to ranked FTS. A trailing `#…` token switches the bar into
 * tag matching (V1): suggestions replace the badge row until the tag is
 * picked or the token completed. A tag's own route is its type page
 * ({@link MobileTypePage}), not this list. The card grid is a reading
 * layout — tap opens; pin and delete stay with the swipeable list.
 */
export function MobileAllNotes({
  query,
  onQueryChange,
  filters,
  onFiltersChange,
}: MobileAllNotesProps): ReactElement {
  const { graph } = useGraph()
  const { settings, updateSettings } = useSettings()
  const { navigate, arrivalSeq, arrivalFocusEditor } = useRouter()
  const { scopeRef, barRef } = useBarHeightVar('--mobile-header-height')
  const bridgeReady = useBridgeReady()
  const enabled = bridgeReady && graph !== null

  // The All-tab double-tap (`focusEditor` arrivals) lands in the search bar,
  // the tab's capture surface — the daily double-tap's All-flavored twin.
  const searchInputRef = useRef<HTMLInputElement>(null)
  useArrivalFocus({ arrivalSeq, arrivalFocusEditor, target: searchInputRef })

  // Defer the query the index sees (desktop's search debounce): fast typing
  // coalesces while the input stays live, and a seeded query (a `search`
  // history entry) catches up within a frame instead of a fixed delay.
  const deferredQuery = useDeferredValue(query)
  const pending = pendingTagToken(query)
  const parsed = useMemo(
    () => buildAllNotesSearch(deferredQuery, filters, null),
    [deferredQuery, filters],
  )

  const { data: facets } = useQuery({
    queryKey: allNotesTagsQueryKey(graph?.root),
    queryFn: () => listNoteTags(),
    enabled,
  })
  const { feed, isError, refetch, removeDeletedRow } = useNoteSearchFeed(parsed)
  const hits = feed?.hits

  // The no-text feed (plain or badge-filtered) follows the persisted sort,
  // the Mac list's; typed text keeps relevance ranking. Each result records
  // which kind it is, so the placeholder held while the next query runs keeps
  // its own order, and a sort change reorders in memory with no index call.
  // The index already returns the default order (pinned, then newest), so
  // only another sort pays for a client-side pass.
  const sort = settings.allNotesSort
  const openedAt = useNoteOpensFor(sort)
  const rows = useMemo(() => {
    const ordered =
      feed?.recall === true && sort !== 'updated-desc'
        ? sortNoteList(feed.hits, sort, openedAt)
        : hits
    return (ordered ?? []).map(rowForHit)
  }, [feed, hits, sort, openedAt])
  // A file-type badge lists the vault's loose files of that kind in place of
  // the notes: the cards a folder page shows, from every folder. With no
  // badge, the PDFs and HTML pages sit above the notes, as on the Mac.
  const filesOnly = !fileKindShowsNotes(filters.fileKind)
  const showsPages = filters.fileKind === null
  const { files: vaultFiles, loading: filesLoading } = useLooseFilesQuery(
    filesOnly || showsPages ? '' : null,
    true,
  )
  const files = useMemo(
    () => filesForFilters(vaultFiles, parsed.text, filters),
    [vaultFiles, parsed.text, filters],
  )
  const pages = useMemo(() => (showsPages ? pagesBesideNotes(files) : []), [showsPages, files])
  // The list layout's rows, in the persisted sort (the grid sorts its cards).
  const listedFiles = useMemo(() => sortLooseFiles(files, sort, openedAt), [files, sort, openedAt])
  const { resolveImageUrl, openAsset } = useAssetPersistence(graph?.generation ?? null)
  const { openAsset: openFile, viewer: fileViewer } = useAssetOpener({
    resolveUrl: resolveImageUrl,
    openExternally: openAsset,
  })
  const openVaultFile = (path: string): void => void openFile(path)
  const pagesSection =
    pages.length === 0 ? undefined : (
      <div>
        <FolderFilesSection
          files={pages}
          onOpen={openVaultFile}
          lines={(hits ?? []).length === 0 ? null : PAGE_ROWS}
          className="px-4 pb-1 pt-3"
        />
        {(hits ?? []).length > 0 ? (
          <h2 className="px-4 pt-3 text-[13px] font-medium text-text-muted">Notes</h2>
        ) : null}
      </div>
    )
  const [sorting, setSorting] = useState(false)
  const pristine = parsed.text === '' && !parsed.filtered
  const view: NotesLayout = settings.allNotesView === 'grid' ? 'grid' : 'list'
  const setView = (next: NotesLayout): void => {
    haptic('selection')
    updateSettings({ allNotesView: next })
  }

  const addPendingTag = (facet: NoteTagFacet): void => {
    const key = foldTag(facet.tag)
    if (!filters.tags.includes(key)) {
      onFiltersChange(withFilterChange(filters, { tags: [...filters.tags, key] }))
    }
    onQueryChange(pending?.rest ?? '')
  }

  return (
    <div ref={scopeRef} className="relative flex h-full w-screen flex-col">
      {/* Notes and Tasks are root tabs the bottom bar already names: the
          title stays for VoiceOver only, so the search sits at the top. */}
      <h1 className="sr-only">Notes</h1>
      <header
        ref={barRef}
        className="mobile-glass-bar absolute inset-x-0 top-0 z-30 space-y-2 px-4 pb-2"
        style={{ paddingTop: 'calc(env(safe-area-inset-top) + 0.25rem)' }}
      >
        <div className="flex items-center gap-1">
          <SearchInput
            ref={searchInputRef}
            placeholder="Search anything…"
            aria-label="Search notes"
            value={query}
            onValueChange={onQueryChange}
          />
          <SortButton
            sort={sort}
            onPress={() => {
              setSorting(true)
            }}
          />
          <LayoutToggle view={view} onChange={setView} />
        </div>
        {pending !== null ? (
          <TagSuggestions
            facets={matchingTagFacets(facets ?? [], pending.partial)}
            onPick={addPendingTag}
          />
        ) : (
          <FilterBar filters={filters} onFiltersChange={onFiltersChange} facets={facets ?? []} />
        )}
      </header>
      {/* Undefined hits mean "still fetching" only while the query can run —
          with no bridge/graph it never will, and the empty state is honest. */}
      {filesOnly ? (
        filesLoading ? (
          <div
            className="flex flex-1 items-center justify-center"
            style={{ paddingTop: 'var(--mobile-header-height, 0px)' }}
            aria-label="Loading files"
          >
            <Spinner className="size-5 text-text-muted" />
          </div>
        ) : files.length === 0 ? (
          <Empty icon={<SearchOff className="size-6" />} message="No matching files" />
        ) : view === 'grid' ? (
          <NoteCardGrid
            rows={NO_ROWS}
            onOpen={openVaultFile}
            files={files}
            onOpenFile={openVaultFile}
          />
        ) : (
          <FileRowList files={listedFiles} onOpen={openVaultFile} />
        )
      ) : isError ? (
        <div
          role="alert"
          className="flex flex-1 flex-col items-center justify-center gap-3 px-6 text-center"
          style={{ paddingTop: 'var(--mobile-header-height, 0px)' }}
        >
          <SearchOff className="size-6 text-text-muted" />
          <p className="text-sm text-text-muted">Couldn’t load your notes.</p>
          <Button variant="outline" onClick={() => void refetch()}>
            Try again
          </Button>
        </div>
      ) : enabled && hits === undefined ? (
        <div
          className="flex flex-1 items-center justify-center"
          style={{ paddingTop: 'var(--mobile-header-height, 0px)' }}
          aria-label="Loading notes"
        >
          <Spinner className="size-5 text-text-muted" />
        </div>
      ) : (hits ?? []).length === 0 && pagesSection === undefined ? (
        pristine ? (
          <Empty icon={<Note className="size-6" />} message="No notes yet" />
        ) : (
          <Empty icon={<SearchOff className="size-6" />} message="No matches" />
        )
      ) : view === 'grid' ? (
        <NoteCardGrid
          rows={rows}
          onOpen={(path) => navigate(routeForPath(path))}
          leading={pagesSection}
        />
      ) : (
        <NoteRowList
          rows={rows}
          onOpen={(path) => navigate(routeForPath(path))}
          onDeleted={removeDeletedRow}
          leading={pagesSection}
        />
      )}
      <AllNotesSortDrawer
        open={sorting}
        onOpenChange={setSorting}
        sort={sort}
        onSortChange={(next) => updateSettings({ allNotesSort: next })}
      />
      {fileViewer}
    </div>
  )
}

/**
 * Opens the sort sheet. Tinted while the list is in a non-default order, so
 * an alphabetical list never reads as "recent first" at a glance.
 */
function SortButton({ sort, onPress }: { sort: AllNotesSort; onPress: () => void }): ReactElement {
  const custom = sort !== 'updated-desc'
  // The name stays "Sort" (the current order is the description), so the
  // control never collides with other buttons by name ("Newest" vs "New").
  const summaryId = useId()
  return (
    <button
      type="button"
      aria-label="Sort"
      aria-describedby={summaryId}
      aria-haspopup="dialog"
      onClick={onPress}
      className={cn(
        'flex size-12 shrink-0 items-center justify-center rounded-full transition-colors duration-150 motion-reduce:transition-none',
        custom
          ? 'bg-accent-soft text-accent-soft-text'
          : 'bg-surface-hover text-text-muted active:bg-surface-active',
      )}
    >
      <SortVertical aria-hidden className="size-4" />
      <span id={summaryId} className="sr-only">
        {allNotesSortSummary(sort)}
      </span>
    </button>
  )
}

/** The `#…` tag-matching mode's suggestion row (replaces the badge row). */
function TagSuggestions({
  facets,
  onPick,
}: {
  facets: NoteTagFacet[]
  onPick: (facet: NoteTagFacet) => void
}): ReactElement {
  if (facets.length === 0) {
    return <p className="pb-1 text-xs text-text-muted">No matching types</p>
  }
  return (
    <div className="flex gap-1.5 overflow-x-auto pb-1" role="listbox" aria-label="Matching types">
      {facets.map((facet) => (
        <button
          key={facet.tag}
          type="button"
          role="option"
          aria-selected={false}
          onClick={() => onPick(facet)}
          className="flex h-11 shrink-0 items-center gap-1 whitespace-nowrap rounded-full border border-border px-4 text-sm font-medium text-text-muted"
        >
          #{facet.tag}
          <span className="opacity-60">{facet.count}</span>
        </button>
      ))}
    </div>
  )
}

function Empty({ icon, message }: { icon: ReactElement; message: string }): ReactElement {
  return (
    <div
      className="flex flex-1 flex-col items-center justify-center gap-2 text-text-muted"
      style={{ paddingTop: 'var(--mobile-header-height, 0px)' }}
    >
      {icon}
      <p className="text-sm">{message}</p>
    </div>
  )
}

import {
  useCallback,
  useDeferredValue,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactElement,
} from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  EMPTY_TAG_TYPE,
  errorMessage,
  findFolder,
  foldTag,
  isDaily,
  listNotes,
  filterLooseFiles,
  filterLooseFilesByKind,
  fileKindShowsNotes,
  pagesBesideNotes,
  sortNoteList,
  type ClassifiedNoteListEntry,
  type FileKindFilter,
  type NoteListFilter,
  type TimelineZoom,
  type NoteListFolder,
  type SavedCollectionView,
  type TagPropertyType,
  type LooseFile,
  type FolderTreeFolder,
} from '@kore/core'
import { Check, Settings, Sliders } from '@/components/icons'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import { TagConfigDialog } from '@/components/tags/tag-config-dialog'
import { toast } from '@/components/ui/toast'
import { FolderPathTitle } from '@/components/folder-path-title'
import { cn } from '@/lib/utils'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useCollection, useTagChildren } from '@/hooks/use-collection'
import { useElementHeight } from '@/hooks/use-element-height'
import { useFolderTree } from '@/hooks/use-folder-tree'
import { tagTypeQueryKey, useTagType } from '@/hooks/use-tag-type'
import { useTemplateValues } from '@/hooks/use-template-values'
import { createTitledCollectionNote } from '@/lib/tags/create-collection-note'
import { addTagProperty, removeTagProperty } from '@/lib/tags/schema-edits'
import { setPeekPath } from '@/lib/selection/peek-store'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { allNotesQueryKey } from '@/lib/notes/all-notes-query'
import type { ModClickEvent } from '@/lib/windows/open-in-new-window'
import { useListSelection } from '@/lib/selection/use-list-selection'
import { useScrollRestoration } from '@/lib/use-scroll-restoration'
import { useScrollToIndexBridge } from '@/lib/use-scroll-to-index-bridge'
import { useGraph } from '@/providers/graph-provider'
import { useNoteOpensFor } from '@/lib/note-opens'
import { useAssetPersistence } from '@/editor/use-asset-persistence'
import { useAssetOpener } from '@/hooks/use-asset-opener'
import { FileKindMenu } from './file-kind-menu'
import { useLooseFilesQuery } from './folder-files'
import { useSettings } from '@/providers/settings-provider'
import { routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { AllNotesBulkBar } from './all-notes-bulk-bar'
import { AllNotesGrid } from './all-notes-grid'
import { AllNotesTable } from './all-notes-table'
import { AllNotesViewControls } from './all-notes-view-controls'
import {
  applyCollectionFilters,
  CollectionFilterMenu,
  type CollectionFilter,
  type CollectionFilterMatch,
} from './collection-filter-menu'
import { ExpandingSearch } from '@/components/ui/expanding-search'
import { CollectionGroupMenu } from './collection-group-menu'
import { TypeFilterMenu } from './type-filter-menu'
import { searchCollectionEntries } from './collection-search'
import { CollectionBoard, tableGroupRows } from './collection-board'
import { CollectionCalendar } from './collection-calendar'
import { CollectionTimeline } from './collection-timeline'
import { LIVE_COLLECTION_VIEW_ID } from './collection-view-model'
import { timelineFieldsOf } from '@/lib/tags/timeline-layout'
import { CollectionOptionsMenu } from './collection-options-menu'
import { CollectionTable } from './collection-table'
import { TagChildrenFilter } from './tag-children-filter'
import { CollectionViewTabs } from './collection-view-tabs'
import { NoteListContextMenu } from '@/components/notes/note-context-menu'
import { NoteTrashDialog } from '@/components/notes/note-trash-dialog'
import { ScrollVeil } from '@/components/scroll-veil'
import { SearchPill } from '@/components/ui/search-pill'
import { FolderSettingsMenu } from './folder-settings-menu'
import { FolderSubfolders } from './folder-subfolders'
import { NewFolderNoteButton } from './new-folder-note-button'
import { NewNoteButton } from './new-note-button'
import { TagMentionsSection } from './tag-mentions-section'
import { TagTasksSection } from './tag-tasks-section'
import { TagPageDescription } from './tag-page-description'
import { TagPageTitle } from './tag-page-title'
import { useAllNotesKeyboard } from './use-all-notes-keyboard'
import { useFolderIncludesSubfolders } from './use-folder-includes-subfolders'
import { useCollectionSavedViews, useCollectionViewSettings } from './use-collection-view-settings'
import { isModEvent } from '@meowdown/core'

interface AllNotesScreenProps {
  filter: NoteListFilter
}

/** A type with no stored views: one stable list, so the tabs never re-key. */
const NO_TYPE_VIEWS: readonly SavedCollectionView[] = []

/** The notes a file-kind filter lists: none, one stable list. */
const NO_NOTES: ClassifiedNoteListEntry[] = []

const NO_LOOSE_FILES: readonly LooseFile[] = []

/** A folder with no subfolders, or a page that isn't a folder's. */
const NO_SUBFOLDERS: readonly FolderTreeFolder[] = []

/**
 * The All Notes screen (a routed view, like settings): every non-daily note,
 * newest first. The active tag lives on the route so back/forward and "open a
 * note, come back" keep it. Daily notes are deliberately absent from the
 * unfiltered view, but appear when they match the active tag.
 *
 * A routed tag renders as that tag's own page rather than "All Notes with a
 * filter on": the tag is the title, the filter tabs stay on the unfiltered
 * view only, and the schema gear sits in the header. Every tag is a
 * collection: a tag with no definition note renders the same table over a
 * zero-property schema. Collection tools live on a Notion-style view bar
 * (tabs + filter / columns / options) under the title on every layout
 * (TDR 0005) — the entry point that used to hide behind the sidebar's
 * hover gear.
 *
 * A routed folder is that folder's page (Notion's page of child pages): a
 * breadcrumb of its parents, its subfolders as chips, its loose files as a
 * few compact rows, then its notes in the
 * same list/grid as All notes (its subfolders' notes included unless the
 * folder's settings say otherwise), with a title filter, the settings gear,
 * and a "+" that creates the note in the folder.
 *
 * Rows are multi-selectable (V1 parity): click to select (⌘ toggle, Shift
 * range), the indicator gutter toggles, the subject or a double-click opens.
 * Keyboard shortcuts act on the selection — ↑/↓ (Shift to extend), ⌘A select
 * all, Return open, ⌘⌫ trash (to the OS trash, after a confirm), Esc clear.
 *
 * Owns its scroll container (the daily stream's shape, not `ScrollRestored`'s)
 * so the header and filter bar stay put while the virtualized table scrolls,
 * wired to the router's per-entry scroll memory by hand.
 */
export function AllNotesScreen({ filter }: AllNotesScreenProps): ReactElement {
  const tag = filter.kind === 'tag' ? filter.tag : null
  // A type chip on All notes narrows the list in place: same query as the
  // tag page, but none of its page chrome (title, collection views).
  const listTag = tag ?? (filter.kind === 'all' ? (filter.tag ?? null) : null)
  const inbox = filter.kind === 'inbox'
  const folderPath = filter.kind === 'folder' ? filter.folder : null
  const [includeSubfolders, setIncludeSubfolders] = useFolderIncludesSubfolders(folderPath)
  // The title filter is ephemeral and belongs to one folder: moving to
  // another clears it.
  const [titleQuery, setTitleQuery] = useState('')
  // The File type menu (Notes and folder pages): notes only, or one kind of
  // loose file in place of the notes. The Notes page keeps its choice like
  // its sort and layout; a folder page's is ephemeral like its title filter.
  const { settings, updateSettings } = useSettings()
  const [folderFileKind, setFolderFileKind] = useState<FileKindFilter | null>(null)
  const [lensFolder, setLensFolder] = useState(folderPath)
  if (lensFolder !== folderPath) {
    setLensFolder(folderPath)
    setTitleQuery('')
    setFolderFileKind(null)
  }
  const fileKind = folderPath === null ? settings.allNotesFileKind : folderFileKind
  const kindFilter = tag === null ? fileKind : null
  const filesOnly = !fileKindShowsNotes(kindFilter)
  const folder = useMemo<NoteListFolder | null>(
    () => (folderPath === null ? null : { path: folderPath, recursive: includeSubfolders }),
    [folderPath, includeSubfolders],
  )
  const folderTree = useFolderTree()
  // The subfolder cards sit above the table in its scroller; the table's
  // virtualizer is told how tall they are.
  const [subfoldersHeight, setSubfoldersElement] = useElementHeight()
  const folderNode =
    folderPath === null || folderTree === null ? null : findFolder(folderTree, folderPath)
  const { graph } = useGraph()
  const { resolveImageUrl, openAsset } = useAssetPersistence(graph?.generation ?? null)
  // A folder's file cards open files as a note's file chips do.
  const { openAsset: openFile, viewer: fileViewer } = useAssetOpener({
    resolveUrl: resolveImageUrl,
    openExternally: openAsset,
  })
  // Every tag is a collection (TDR 0005, amended): a tag with no definition
  // note reads as the zero-property schema, so the table always exists on a
  // tag route. Only the unfiltered list (no tag) has no collection, and a
  // stored 'table' renders as 'list' there — never a broken surface.
  const loadedTagType = useTagType(tag)
  const tagType = loadedTagType === null ? EMPTY_TAG_TYPE : loadedTagType
  const collectionAvailable = tag !== null && tagType !== undefined
  const tagKey = tag === null ? null : foldTag(tag)
  // The persisted per-tag view preferences: active layout, sort, board
  // grouping, and the table's column layout — see use-collection-view-settings.
  const {
    boardProperties,
    boardGroupProperty,
    boardAvailable,
    calendarDateProperty,
    calendarAvailable,
    view,
    setViewMode,
    collectionView,
    collectionSorts,
    setCollectionSorts,
    setCollectionGroup,
    tableGroupProperty,
    tableGroupProperties,
    setTableGroup,
    hiddenColumns,
    columnWidths,
    frozenColumns,
    visibleTagType,
    setColumnWidth,
    toggleColumnHidden,
    setFrozenColumns,
  } = useCollectionViewSettings(tagKey, collectionAvailable ? tagType : null)
  // The schema dialog, opened from the header gear or a column's menu.
  const [editingSchema, setEditingSchema] = useState(false)
  const queryClient = useQueryClient()
  const resolveTemplateValues = useTemplateValues()
  // The one-gesture schema edits (the header's "+", a column's Delete): the
  // same writer as the dialog, then the type query refreshes in place.
  const refreshTagType = useCallback(async () => {
    if (tag !== null) {
      await queryClient.invalidateQueries({ queryKey: tagTypeQueryKey(graph?.root, tag) })
    }
  }, [queryClient, graph?.root, tag])
  const addProperty = useCallback(
    async (name: string, propertyType: TagPropertyType) => {
      if (tag === null || graph === null) {
        return
      }
      await addTagProperty(tag, graph.generation, name, propertyType)
      await refreshTagType()
    },
    [tag, graph, refreshTagType],
  )
  const deleteProperty = useCallback(
    async (key: string) => {
      if (tag === null || graph === null) {
        return
      }
      try {
        await removeTagProperty(tag, graph.generation, key)
        await refreshTagType()
      } catch (error) {
        toast.add({
          type: 'error',
          title: "Couldn't delete the property",
          description: errorMessage(error),
        })
      }
    },
    [tag, graph, refreshTagType],
  )
  const createRow = useCallback(
    async (title: string) => {
      if (tag === null || graph === null) {
        return
      }
      try {
        await createTitledCollectionNote(
          tag,
          graph.generation,
          title,
          tagType,
          await resolveTemplateValues(null),
        )
      } catch (error) {
        toast.add({
          type: 'error',
          title: "Couldn't create the note",
          description: errorMessage(error),
        })
      }
    },
    [tag, graph, tagType, resolveTemplateValues],
  )
  const { navigate } = useRouter()
  const navigateNoteLink = useNoteLinkNavigation()
  // The scroll container lives in state, not a ref, so scroll restoration
  // re-runs its restore once the element attaches (a callback ref re-renders;
  // a plain ref would still be null during the restore effect on the first,
  // warm-cache-only mount). The table virtualizes against this container as its
  // parent, so it no longer needs the element handed down.
  const [scrollElement, setScrollElement] = useState<HTMLDivElement | null>(null)
  // The surface, so the keyboard shortcuts can scope to it (and focus it on mount).
  const rootRef = useRef<HTMLDivElement>(null)

  const bridgeReady = useBridgeReady()
  const enabled = bridgeReady && graph !== null

  const { data: allNotes } = useQuery({
    queryKey: allNotesQueryKey(graph?.root, listTag, folder),
    queryFn: () => listNotes({ tag: listTag, folder }),
    enabled,
  })
  // The Type pill's "No type" count is the whole vault's, so while a type
  // narrows the list it reads the unfiltered list (cached, shared with All).
  const { data: everyNote } = useQuery({
    queryKey: allNotesQueryKey(graph?.root, null, null),
    queryFn: () => listNotes({ tag: null, folder: null }),
    enabled: enabled && folderPath === null && tag === null && listTag !== null,
  })
  const allNotesSort = settings.allNotesSort
  const openedAt = useNoteOpensFor(allNotesSort)
  const inboxNotes = useMemo(() => allNotes?.filter((note) => note.isInbox), [allNotes])
  const noTypeCount = useMemo(
    () =>
      listTag === null ? inboxNotes?.length : everyNote?.filter((note) => note.isInbox).length,
    [listTag, inboxNotes, everyNote],
  )
  const titleNeedle = titleQuery.trim().toLocaleLowerCase()
  const matchingNotes = useMemo(
    () =>
      titleNeedle === ''
        ? allNotes
        : allNotes?.filter((note) => note.title.toLocaleLowerCase().includes(titleNeedle)),
    [allNotes, titleNeedle],
  )
  const unsortedNotes = filesOnly ? NO_NOTES : inbox ? inboxNotes : matchingNotes
  const notes = useMemo(
    () => (unsortedNotes ? sortNoteList(unsortedNotes, allNotesSort, openedAt) : unsortedNotes),
    [unsortedNotes, allNotesSort, openedAt],
  )

  // The grid isn't a collection view, but on a typed tag its cards carry
  // property chips — so the projection loads there too (Plan 28 slice 2).
  const collectionWanted = collectionView || (view === 'grid' && collectionAvailable)
  // Tags that build on this one (Plan 33 B2) list their notes here too,
  // unless the "only #tag" filter is on; ephemeral like the property filters.
  const tagChildren = useTagChildren(collectionAvailable ? tag : null)
  const [ownOnly, setOwnOnly] = useState(false)
  const collection = useCollection(collectionWanted ? tag : null, collectionSorts, {
    ownOnly: ownOnly && tagChildren.length > 0,
  })
  // Property filters are ephemeral (unlike the persisted sort) and belong to
  // one tag's schema — a tag switch drops them at render time.
  const [collectionFilters, setCollectionFilters] = useState<CollectionFilter[]>([])
  const [filterMatch, setFilterMatch] = useState<CollectionFilterMatch>('all')
  const [tableQuery, setTableQuery] = useState('')
  const deferredTableQuery = useDeferredValue(tableQuery)
  const [filterTag, setFilterTag] = useState(tag)
  if (filterTag !== tag) {
    setFilterTag(tag)
    setCollectionFilters([])
    setFilterMatch('all')
    setTableQuery('')
    setOwnOnly(false)
  }
  const filteredCollection = useMemo(
    () =>
      collection === undefined || tagType === undefined
        ? collection
        : searchCollectionEntries(
            tagType,
            applyCollectionFilters(tagType, collection, collectionFilters, filterMatch),
            deferredTableQuery,
          ),
    [collection, tagType, collectionFilters, filterMatch, deferredTableQuery],
  )
  // Property filters belong to the collection, not the table: the card grid
  // (and export) read the same filtered set so a filter applied on masonry
  // actually hides cards.
  const gridNotes = useMemo(() => {
    const narrowed = collectionFilters.length > 0 || deferredTableQuery.trim() !== ''
    if (notes === undefined || !narrowed || filteredCollection === undefined) {
      return notes
    }
    const allowed = new Set(filteredCollection.map((entry) => entry.path))
    return notes.filter((note) => allowed.has(note.path))
  }, [notes, collectionFilters, deferredTableQuery, filteredCollection])

  // A folder's loose files share its title filter and File type; a property
  // filter asks about notes, which a file never matches. On the Notes page a
  // file kind lists the whole vault's, and with no File type its PDFs and
  // HTML pages are listed among the notes, the way a folder's files are.
  const showsPages = folderPath === null && kindFilter === null && listTag === null && !inbox
  const { files: looseFilesHere, loading: looseFilesLoading } = useLooseFilesQuery(
    folderPath ?? (filesOnly || showsPages ? '' : null),
    folderPath === null || includeSubfolders,
  )
  const folderFiles = useMemo(
    () =>
      collectionFilters.length > 0
        ? []
        : filterLooseFilesByKind(filterLooseFiles(looseFilesHere, titleNeedle), kindFilter),
    [looseFilesHere, collectionFilters, titleNeedle, kindFilter],
  )
  // The files listed with the notes, rows or cards like them, in one order.
  const filesAmongNotes = useMemo(
    () =>
      folderPath !== null || filesOnly
        ? folderFiles
        : showsPages
          ? pagesBesideNotes(folderFiles)
          : NO_LOOSE_FILES,
    [folderPath, filesOnly, folderFiles, showsPages],
  )
  // A folder's subfolders take the view's shape: cards above the grid, the
  // first rows of the list.
  const subfolders = folderNode?.folders ?? NO_SUBFOLDERS
  const subfoldersAsRows = view !== 'grid'
  const openLooseFile = useCallback(
    (path: string) => {
      void openFile(path)
    },
    [openFile],
  )

  // The table's row shelves (Plan 29 V1b), computed here — not in the table
  // — so the selection's flat order below reads off the same grouping.
  const tableGroups = useMemo(
    () =>
      view === 'table' && tableGroupProperty !== null && filteredCollection !== undefined
        ? tableGroupRows(filteredCollection, tableGroupProperty)
        : null,
    [view, tableGroupProperty, filteredCollection],
  )

  // Named collection tabs (TDR 0005): each is a mode + sort + grouping +
  // filter bundle. An empty list is one synthetic Table (or the live layout).
  const {
    tabs,
    activeViewId,
    applySavedView,
    addView,
    deleteSavedView,
    moveSavedView,
    shiftSavedView,
    updateActiveTimeline,
  } = useCollectionSavedViews({
    tagKey,
    typeViews:
      loadedTagType === undefined || loadedTagType === null
        ? loadedTagType
        : (loadedTagType.views ?? NO_TYPE_VIEWS),
    view,
    collectionSorts,
    boardGroupProperty,
    tableGroupProperty,
    calendarAvailable,
    collectionFilters,
    filterMatch,
    setViewMode,
    setCollectionSorts,
    setCollectionGroup,
    setTableGroup,
    setCollectionFilters,
    setFilterMatch,
  })
  // The timeline's bar fields and zoom ride on its saved tab; the unsaved
  // live tab keeps its zoom for the visit.
  const activeTab = tabs.find((entry) => entry.id === activeViewId) ?? null
  const [liveTimelineZoom, setLiveTimelineZoom] = useState<TimelineZoom>('month')
  const timelineZoom =
    activeViewId === LIVE_COLLECTION_VIEW_ID ? liveTimelineZoom : (activeTab?.zoom ?? 'month')
  const setTimelineZoom = (zoom: TimelineZoom): void => {
    if (activeViewId === LIVE_COLLECTION_VIEW_ID) {
      setLiveTimelineZoom(zoom)
    } else {
      updateActiveTimeline({ zoom })
    }
  }
  const timelineFields = useMemo(
    () =>
      view === 'timeline' && tagType !== undefined
        ? timelineFieldsOf(tagType.properties, { start: activeTab?.start, end: activeTab?.end })
        : null,
    [view, tagType, activeTab?.start, activeTab?.end],
  )
  const ready = notes !== undefined
  const { onScroll } = useScrollRestoration(scrollElement, ready)

  // The flat, render-order paths the selection and its shortcuts act on —
  // the collection's own order while the table view sorts by a property.
  const orderedPaths = useMemo(
    () =>
      tableGroups !== null
        ? tableGroups.flatMap((group) => group.entries.map((entry) => entry.path))
        : collectionView
          ? (filteredCollection ?? []).map((entry) => entry.path)
          : (notes ?? []).map((note) => note.path),
    [tableGroups, collectionView, filteredCollection, notes],
  )
  const selection = useListSelection(orderedPaths)
  const openNote = useCallback(
    (path: string, event?: ModClickEvent) =>
      navigateNoteLink({
        target: routeForPath(path),
        openInSplit: event !== undefined && isModEvent(event),
      }),
    [navigateNoteLink],
  )
  // The Notes page's two filters compose: Inbox and the type chips narrow
  // the notes, File type picks notes or one kind of loose file. A loose file
  // has no type and is never in the Inbox, so a file kind lists the whole
  // vault's (All) and a narrowing chip lists notes: each control always
  // says what the list shows, and neither hides the other.
  const handleFilterSelect = useCallback(
    (next: NoteListFilter) => {
      const narrowsNotes = next.kind === 'inbox' || (next.kind === 'all' && next.tag != null)
      if (narrowsNotes && !fileKindShowsNotes(fileKind)) {
        updateSettings({ allNotesFileKind: null })
      }
      navigate({ kind: 'allNotes', filter: next })
    },
    [navigate, fileKind, updateSettings],
  )
  const handleFileKindChange = useCallback(
    (next: FileKindFilter | null) => {
      if (folderPath !== null) {
        setFolderFileKind(next)
        return
      }
      updateSettings({ allNotesFileKind: next })
      if (!fileKindShowsNotes(next) && (inbox || listTag !== null)) {
        navigate({ kind: 'allNotes', filter: { kind: 'all' } })
      }
    },
    [folderPath, updateSettings, inbox, listTag, navigate],
  )

  // The bulk-trash confirm: the screen owns whether it's open and which paths it
  // acts on (snapshotted at open time, since the delete prunes the live
  // selection); the dialog owns the delete and its error. Daily rows remain
  // selectable for keyboard navigation, but are never valid trash targets.
  const [confirmingTrash, setConfirmingTrash] = useState(false)
  const [pendingPaths, setPendingPaths] = useState<readonly string[]>([])
  // The live selection as a stable array — the bulk bar takes it whole (tag
  // and move accept dailies) and trash takes it minus the dailies, which the
  // delete helper refuses.
  const selectedPaths = useMemo(() => [...selection.selected], [selection.selected])
  const trashableSelectedPaths = useMemo(
    () => selectedPaths.filter((path) => !isDaily(path)),
    [selectedPaths],
  )
  const openTrashConfirm = useCallback(() => {
    if (trashableSelectedPaths.length === 0) {
      return
    }
    setPendingPaths(trashableSelectedPaths)
    setConfirmingTrash(true)
  }, [trashableSelectedPaths])

  // The table owns the virtualizer; the bridge lets the keyboard nav pull an
  // off-screen (unmounted) row into view through the virtualizer's scrollToIndex.
  const { scrollToIndex, registerScrollToIndex } = useScrollToIndexBridge()

  useAllNotesKeyboard({
    selection,
    // The card grid, board, and calendar have no selection affordance, so the
    // list shortcuts would act on rows the user can't see selected — disarm.
    orderedPaths:
      view === 'grid' || view === 'board' || view === 'calendar' || view === 'timeline'
        ? []
        : orderedPaths,
    onOpen: openNote,
    onRequestTrash: openTrashConfirm,
    rootRef,
    scrollToIndex,
  })

  // Move focus into the surface on mount so the shortcuts work the moment you
  // navigate here, without first clicking the list (mirrors the Tasks view).
  useEffect(() => {
    rootRef.current?.focus({ preventScroll: true })
  }, [])

  // Exactly one selected row is the side peek: the context rail previews it
  // (Details has nothing else to say on this route). Cleared on the way out.
  const peekPath = selectedPaths.length === 1 ? (selectedPaths[0] ?? null) : null
  useEffect(() => {
    setPeekPath(peekPath)
    return () => setPeekPath(null)
  }, [peekPath])

  return (
    <div
      ref={rootRef}
      tabIndex={-1}
      aria-label={
        folderPath !== null ? `Folder ${folderPath}` : tag === null ? 'All notes' : `#${tag}`
      }
      // The grid's cards stand on the sunken ground (grid-card-classes.ts);
      // every other view keeps the page, and a folder's cards sink on it.
      data-card-ground={view === 'grid' ? undefined : 'page'}
      // `relative`: the floating bulk bar positions against this root.
      className={cn(
        'relative flex h-full min-h-0 flex-col outline-none',
        view === 'grid' && 'bg-surface-sunken [--veil-ground:var(--surface-sunken)]',
      )}
    >
      <AllNotesBulkBar
        paths={selectedPaths}
        trashablePaths={trashableSelectedPaths}
        notes={notes}
        tagType={collectionAvailable ? tagType : null}
        onRequestTrash={openTrashConfirm}
        onDone={selection.clear}
      />
      <header className="flex h-14 flex-none items-center justify-between gap-3 pl-12 pr-7">
        {folderPath !== null ? (
          <FolderPathTitle folder={folderPath} className="flex-1" />
        ) : tag === null ? (
          <h1 className="app-bar-title text-text">Notes</h1>
        ) : (
          <TagPageTitle tag={tag} icon={tagType?.icon} />
        )}
        {tag === null ? (
          <div className="flex flex-none items-center gap-2">
            {folderPath !== null ? (
              <SearchPill label="Filter notes" value={titleQuery} onValueChange={setTitleQuery} />
            ) : (
              <TypeFilterMenu
                filter={filter}
                noTypeCount={noTypeCount}
                onSelect={handleFilterSelect}
              />
            )}
            <FileKindMenu value={fileKind} onChange={handleFileKindChange} />
            <AllNotesViewControls view={view} onViewChange={setViewMode} />
            {folderPath !== null ? (
              <>
                <FolderSettingsMenu
                  includeSubfolders={includeSubfolders}
                  onIncludeSubfoldersChange={setIncludeSubfolders}
                />
                <NewFolderNoteButton folder={folderPath} />
              </>
            ) : (
              <NewNoteButton tag={tag} />
            )}
          </div>
        ) : null}
      </header>
      <TagPageDescription tag={tag} />
      <TagTasksSection tag={tag} />
      <TagMentionsSection tag={tag} />
      {collectionAvailable && tag !== null ? (
        <div className="flex flex-none flex-wrap items-center justify-between gap-3 pb-3 pl-12 pr-7">
          <CollectionViewTabs
            tabs={tabs}
            activeViewId={activeViewId}
            boardAvailable={boardAvailable}
            calendarAvailable={calendarAvailable}
            onSelect={(tab) => {
              if (tab.id !== activeViewId) {
                applySavedView(tab)
              }
            }}
            onAdd={addView}
            onDelete={deleteSavedView}
            onMove={moveSavedView}
            onShift={shiftSavedView}
          />
          <div className="flex flex-wrap items-center gap-1">
            <ExpandingSearch
              value={tableQuery}
              onChange={setTableQuery}
              label={`Search ${tag}`}
              placeholder="Search…"
            />
            {(view === 'table' || view === 'timeline') && tableGroupProperties.length > 0 ? (
              <CollectionGroupMenu
                properties={tableGroupProperties}
                value={tableGroupProperty?.key ?? null}
                allowNone
                onChange={setTableGroup}
              />
            ) : null}
            {view === 'board' && boardProperties.length > 1 ? (
              <CollectionGroupMenu
                properties={boardProperties}
                value={boardGroupProperty?.key ?? null}
                allowNone={false}
                onChange={(key) => {
                  if (key !== null) {
                    setCollectionGroup(key)
                  }
                }}
              />
            ) : null}
            <TagChildrenFilter
              tag={tag}
              childTags={tagChildren}
              ownOnly={ownOnly}
              onOwnOnlyChange={setOwnOnly}
            />
            <CollectionFilterMenu
              type={tagType}
              entries={collection}
              filters={collectionFilters}
              onChange={setCollectionFilters}
              match={filterMatch}
              onMatchChange={setFilterMatch}
            />
            {view === 'table' && visibleTagType !== null ? (
              <Popover>
                <PopoverTrigger
                  aria-label="Columns"
                  title="Columns and freeze"
                  className="app-icon-button text-text-muted hover:text-text"
                >
                  <Sliders aria-hidden className="size-3.5" />
                </PopoverTrigger>
                <PopoverContent align="end" sideOffset={4} className="w-56 p-1">
                  {tagType.properties.length > 0 ? (
                    <>
                      <p className="px-2 pt-1 pb-0.5 text-2xs font-medium text-text-muted">
                        Visible columns
                      </p>
                      {tagType.properties.map((property) => {
                        const hidden = hiddenColumns.has(property.key)
                        return (
                          <button
                            key={property.key}
                            type="button"
                            role="menuitemcheckbox"
                            aria-checked={!hidden}
                            onClick={() => toggleColumnHidden(property.key)}
                            className="flex w-full items-center gap-2 rounded-sm px-2 py-1.5 text-sm hover:bg-surface-hover"
                          >
                            <Check
                              aria-hidden
                              className={cn(
                                'size-3.5 shrink-0',
                                hidden ? 'opacity-0' : 'opacity-100',
                              )}
                            />
                            <span className="min-w-0 flex-1 truncate text-left">
                              {property.name}
                            </span>
                          </button>
                        )
                      })}
                      <div aria-hidden className="my-1 border-t border-border" />
                    </>
                  ) : null}
                  <p className="px-2 pt-1 pb-0.5 text-2xs font-medium text-text-muted">
                    Freeze columns
                  </p>
                  {[
                    { count: 0, label: 'None' },
                    { count: 1, label: 'Title' },
                    ...visibleTagType.properties.map((property, index) => ({
                      count: index + 2,
                      label: `Up to ${property.name}`,
                    })),
                  ].map((option) => {
                    const effectiveFrozen = Math.min(
                      frozenColumns,
                      1 + visibleTagType.properties.length,
                    )
                    const active = effectiveFrozen === option.count
                    return (
                      <button
                        key={option.count}
                        type="button"
                        role="menuitemradio"
                        aria-checked={active}
                        onClick={() => setFrozenColumns(option.count)}
                        className="flex w-full items-center gap-2 rounded-sm px-2 py-1.5 text-sm hover:bg-surface-hover"
                      >
                        <Check
                          aria-hidden
                          className={cn('size-3.5 shrink-0', active ? 'opacity-100' : 'opacity-0')}
                        />
                        <span className="min-w-0 flex-1 truncate text-left">{option.label}</span>
                      </button>
                    )
                  })}
                </PopoverContent>
              </Popover>
            ) : null}
            <button
              type="button"
              aria-label={`Configure #${tag}`}
              title="Tag settings"
              onClick={() => setEditingSchema(true)}
              className="app-icon-button text-text-muted hover:text-text"
            >
              <Settings aria-hidden className="size-3.5" />
            </button>
            <CollectionOptionsMenu tag={tag} type={tagType} entries={filteredCollection ?? []} />
            <NewNoteButton tag={tag} />
          </div>
        </div>
      ) : null}
      {/* One context menu for the whole list — rows and cards carry
          data-note-path; the menu resolves the note from the click. It wraps
          the scroll container from OUTSIDE: its wrappers are display:contents,
          and the table's virtualizer measures its direct parent — a wrapper
          between the two would hand it a zero-height viewport. The positioned
          wrapper here sits outside that pair, anchoring the scroll veil to
          the container's top edge. */}
      <div className="relative min-h-0 flex-1">
        <NoteListContextMenu>
          <div
            ref={setScrollElement}
            data-testid="all-notes-scroll"
            onScroll={onScroll}
            // Grid cards prepare their previews against this scroller
            // (use-near-viewport.ts).
            data-near-viewport-scroller
            // `contain: paint` makes the clip hard: on WebKit the virtualized
            // rows (each its own compositing layer) could paint above the
            // scroller's top edge, showing through the gap over the sticky
            // table header.
            className="h-full overflow-auto overscroll-x-none [contain:paint]"
          >
            {/* A folder's subfolders scroll away with its notes: above the
                scroller, a folder of many folders left the notes no room. */}
            <div ref={setSubfoldersElement}>
              {subfoldersAsRows ? null : <FolderSubfolders folder={folderNode} />}
            </div>
            {filesOnly && folderFiles.length === 0 ? (
              // Files alone, none of them: say so once they've loaded.
              looseFilesLoading ? null : (
                <p className="py-8 pl-12 pr-7 text-sm text-text-muted">No matching files.</p>
              )
            ) : inbox && notes?.length === 0 ? (
              <p className="py-8 pl-12 pr-7 text-sm text-text-muted">Every note has a type.</p>
            ) : folderPath !== null &&
              notes?.length === 0 &&
              filesAmongNotes.length === 0 &&
              (!subfoldersAsRows || subfolders.length === 0) ? (
              <p className="py-8 pl-12 pr-7 text-sm text-text-muted">
                {titleNeedle !== ''
                  ? 'No notes match the filter.'
                  : includeSubfolders
                    ? 'No notes in this folder.'
                    : 'No notes directly in this folder.'}
              </p>
            ) : view === 'grid' ? (
              <AllNotesGrid
                notes={gridNotes}
                files={filesAmongNotes}
                onOpenFile={openLooseFile}
                tag={listTag}
                type={collectionAvailable ? tagType : null}
                entries={collectionAvailable ? filteredCollection : undefined}
                onOpen={openNote}
              />
            ) : collectionAvailable &&
              view === 'calendar' &&
              calendarDateProperty !== null &&
              tag !== null ? (
              <CollectionCalendar
                entries={filteredCollection}
                property={calendarDateProperty}
                tag={tag}
                type={tagType}
                onOpen={openNote}
              />
            ) : collectionAvailable &&
              view === 'timeline' &&
              timelineFields !== null &&
              tag !== null ? (
              <CollectionTimeline
                entries={filteredCollection}
                fields={timelineFields}
                groupProperty={tableGroupProperty}
                zoom={timelineZoom}
                onZoomChange={setTimelineZoom}
                tag={tag}
                type={tagType}
                onOpen={openNote}
              />
            ) : collectionAvailable &&
              view === 'board' &&
              boardGroupProperty !== null &&
              tag !== null ? (
              <CollectionBoard
                entries={filteredCollection}
                tag={tag}
                type={tagType}
                property={boardGroupProperty}
                onOpen={openNote}
              />
            ) : view === 'table' && collectionAvailable && visibleTagType !== null ? (
              <CollectionTable
                entries={filteredCollection}
                tag={tag}
                type={visibleTagType}
                selection={selection}
                sorts={collectionSorts}
                onSortChange={setCollectionSorts}
                columnWidths={columnWidths}
                onColumnWidthChange={setColumnWidth}
                frozenColumns={frozenColumns}
                onFrozenColumnsChange={setFrozenColumns}
                onEditSchema={() => setEditingSchema(true)}
                onAddProperty={addProperty}
                onDeleteProperty={deleteProperty}
                onHideColumn={toggleColumnHidden}
                onCreateRow={createRow}
                groups={tableGroups}
                onOpen={openNote}
                registerScrollToIndex={registerScrollToIndex}
              />
            ) : (
              <AllNotesTable
                notes={notes}
                tag={listTag}
                selection={selection}
                onOpen={openNote}
                registerScrollToIndex={registerScrollToIndex}
                startMargin={subfoldersHeight}
                folders={subfoldersAsRows ? subfolders : NO_SUBFOLDERS}
                files={filesAmongNotes}
                onOpenFile={openLooseFile}
              />
            )}
          </div>
        </NoteListContextMenu>
        {/* Board and calendar scroll inside their own columns, and the
            list/table views pin a glass header row instead — the melt at the
            container's top edge belongs to the grid alone. */}
        {view === 'grid' ? <ScrollVeil scrollElement={scrollElement} /> : null}
        {fileViewer}
      </div>

      <NoteTrashDialog
        open={confirmingTrash}
        onOpenChange={setConfirmingTrash}
        paths={pendingPaths}
        onTrashed={selection.clear}
      />
      {editingSchema && tag !== null ? (
        <TagConfigDialog
          tag={tag}
          onClose={() => setEditingSchema(false)}
          onRenamed={(renamed) =>
            navigate({ kind: 'allNotes', filter: { kind: 'tag', tag: renamed } })
          }
        />
      ) : null}
    </div>
  )
}

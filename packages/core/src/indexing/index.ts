/**
 * `@kore/core` indexing layer (Plan 04) — the TS pipeline that turns parsed
 * notes into the SQLite projection, plus the typed read getters over it.
 */
export {
  openIndex,
  applyIndexedNote,
  applyIndexedNotes,
  removeFromIndex,
  removeFromIndexBatch,
  moveIndexedRows,
  moveNoteIndexed,
  clearIndex,
  setIndexMeta,
  watchStart,
  watchStop,
} from './commands'
export {
  FILE_CHANGES_EVENT,
  RECONCILE_EVENT,
  subscribeFileChanges,
  subscribeReconcileRequests,
  emitFileChanges,
  type FileChange,
} from './file-changes'
export { setLocalWriteEcho, subscribeOwnWrites } from './local-write-echo'
export { subscribeIcloudConflicts, subscribeIcloudWatchFailed } from './icloud-conflicts'
export { subscribeIndexApplied, type IndexAppliedListener } from './index-applied'
export { INDEX_WRITTEN_EVENT, subscribeIndexWritten } from './index-written'
export { NOTE_MOVED_EVENT, subscribeNoteMoved } from './note-moved'
export {
  subscribeIndexChanges,
  applyIndexChanges,
  type ApplyErrorHandler,
  type IndexApplyResult,
  type MovedHandler,
} from './live'
export { hashContent } from './hash'
export {
  availableTemplatePath,
  birthPathForTitle,
  homePathForTaggedInboxNote,
  typeFoldersForNote,
  tagMemberFolders,
  type TagMemberFolder,
  slugPathForTitle,
  templateSlugPathForTitle,
  titleFilePathForRetitle,
} from './note-paths'
export { listTemplates, type TemplateEntry } from './template-list'
export {
  buildIndexedNote,
  CLAIM_TIER,
  decodeTaskBreadcrumbs,
  encodeTaskBreadcrumbs,
  indexedNoteSchema,
  indexedLinkSchema,
  indexedTagSchema,
  indexedAliasSchema,
  PROJECTION_VERSION,
  PROJECTION_VERSION_KEY,
  type IndexedNote,
  type IndexedLink,
  type IndexedTag,
  type IndexedAlias,
} from './indexed-note'
export {
  indexNote,
  reindexNotesReferencing,
  rebuildIndex,
  reconcileIndex,
  syncIndex,
  type IndexPassOptions,
} from './indexer'
export {
  dailyDatesInRange,
  getBacklinks,
  getBacklinksWithContext,
  getConflictedNotes,
  getDuplicateNoteIds,
  getIndexMeta,
  getLinkSources,
  getPathLinkSources,
  getNote,
  getNoteIdsByPath,
  getNotePreview,
  getNotesByTag,
  countOpenTasksForNotes,
  getOpenTasks,
  getOpenTasksForNote,
  getTasksForTag,
  getProjectNotePaths,
  getTaskProjectLinks,
  getCompletedTasks,
  getPinnedNotes,
  getWikiAddressForPath,
  suggestWikiTargets,
  suggestRelationTargets,
  suggestWikiLinkTargets,
  suggestTags,
  getIndexedFileFacts,
  getIndexedFileFactsByPath,
  listDailyNotes,
  resolveWikiTarget,
  type Backlink,
  type BacklinkContext,
  type BacklinkContextPage,
  type BacklinkContextPageOptions,
  type BacklinkSourceCursor,
  type ConflictedNote,
  type DailyNoteRow,
  type DailyNotesRange,
  type DuplicateIdGroup,
  type NotePreviewRow,
  type NoteRow,
  type NoteTaskRef,
  type OpenTask,
  type PinnedNote,
  type TagSuggestion,
  type WikiLinkSuggestionResult,
} from './queries'
export { resolveNoteTarget } from './resolve-target'
export {
  findUnlinkedOccurrence,
  getUnlinkedMentions,
  MIN_MENTION_TITLE_LENGTH,
  type UnlinkedMention,
} from './unlinked-mentions'
export {
  groupTaskContexts,
  subtaskDepths,
  groupTasks,
  taskDateBucket,
  type TaskContext,
  type TaskGroup,
  type TaskGroupKind,
  type TaskSection,
} from './group-tasks'
export {
  countTasksByView,
  groupTasksForView,
  isFolderNotePath,
  linkedProjectsByTask,
  projectForNote,
  projectForTask,
  taskLocationKey,
  taskViewsFor,
  TASK_VIEWS,
  UPCOMING_DAYS,
  type LinkedTaskProjects,
  type TaskLineLink,
  type TaskProject,
  type TaskView,
} from './task-views'
export {
  countTaskTags,
  parseTaskQuery,
  taskHasTags,
  taskTagKeys,
  toggleQueryTag,
  type TaskQuery,
  type TaskTagCount,
} from './task-tags'
export {
  parseQuickAdd,
  QUICK_ADD_MAX_ADDED,
  type QuickAdd,
  type QuickAddToken,
  type QuickAddTokenKind,
} from './quick-add'
export { getGraphMap, type GraphMap, type GraphMapEdge, type GraphMapNode } from './graph-map'
export {
  getLocalGraph,
  type LocalGraph,
  type LocalGraphDepth,
  type LocalGraphEdge,
  type LocalGraphNode,
  type LocalGraphOptions,
} from './local-graph'
export {
  loadGraphInsights,
  listPrivateNotePaths,
  type ActivityDay,
  type GraphInsights,
  type GraphInsightsOptions,
  type LinkedNoteRank,
} from './insights'
export { loadDayDigests, type DayDigest } from './day-digests'
export {
  loadOnThisDay,
  type DayNote,
  type OnThisDay,
  type OnThisDayOptions,
  type OnThisDayYear,
} from './on-this-day'
export {
  nextOccurrenceAppends,
  nextOccurrenceContent,
  nextOccurrenceDate,
  taskContentDueDate,
  taskContentRepeat,
  type TaskRepeat,
} from './task-repeat'
export {
  compareTaskPriority,
  cycleTaskContentPriority,
  stripTaskContentPriority,
  taskContentPriority,
  taskRawPriority,
  withTaskContentPriority,
  type TaskPriority,
} from './task-priority'
export {
  listNotes,
  recentNotesByFolder,
  listNoteTags,
  listRecentNotes,
  listTagOccurrences,
  type TagOccurrence,
  type NoteListEntry,
  type ClassifiedNoteListEntry,
  type FolderPeekNote,
  type NoteListFolder,
  type NoteListOptions,
  type NoteTagFacet,
  type RecentNoteRow,
  type RecentNotesOptions,
} from './note-list'
export {
  ALL_NOTES_SORT_DEFAULT_DIRECTION,
  allNotesSortFrom,
  allNotesSortParts,
  sortNoteList,
  type AllNotesSortDirection,
  type AllNotesSortField,
  type OpenedAtByPath,
  type SortableNoteRow,
} from './note-list-sort'
export {
  backlinkSortParts,
  pickBacklinkSort,
  type BacklinkSortDirection,
  type BacklinkSortField,
} from './backlink-sort'
export { listTagMentions, type TagMention } from './tag-mentions'
export {
  buildTagTree,
  getTagTree,
  splitTypesFromTags,
  filterTagTree,
  type TypeShelfEntry,
  listTagTreeCounts,
  type TagTreeCount,
  type TagTreeNode,
} from './tag-tree'
export {
  buildFolderTree,
  collectFolderNotePaths,
  getFolderTree,
  findFolder,
  folderTreeAffectedBy,
  folderDisplayName,
  noteFolderCrumbs,
  sameNameFolderHints,
  folderParentCrumbs,
  foldCrumbs,
  type FolderCrumb,
  hasOwnFolders,
  filterFolderTree,
  isProtectedFolder,
  validateFolderName,
  type FolderTreeFolder,
  type FolderTreeNote,
} from './folder-tree'
export {
  rankWikiSuggestions,
  mergeDateSuggestions,
  serializeWikiSuggestionAddress,
  type WikiLinkSuggestion,
  type WikiSuggestion,
  type GeneratedDate,
} from './suggest'
export {
  generateDateSuggestions,
  type DateSuggestion,
  type DateSuggestionContext,
} from './date-suggestions'
export {
  parseHighlights,
  randomNotePath,
  HIGHLIGHT_START,
  HIGHLIGHT_END,
  type HighlightSegment,
} from './search'
export { lineAt, lineSnippet, previewSnippet } from './snippet'
export {
  blockContextAt,
  blockContextLinesAt,
  prepareBlockContext,
  type BlockContextLines,
  type BlockContextSource,
} from './block-context'
export {
  listTagChildren,
  collectionTagKeys,
  tagExtendsLoop,
  listTagParentCandidates,
} from './resolved-tag-types'
export { nextNumbers, startingValuesFor } from './starting-values'
export { extractSnippetTasks, type SnippetTask } from './snippet-tasks'
export {
  getTagType,
  listTagTypes,
  listCollection,
  TITLE_SORT_KEY,
  effectiveCollectionSorts,
  compareCollectionEntries,
  UPDATED_SORT_KEY,
  listNoteTagTypes,
  listTagsOnNote,
  listTagsOnNotes,
  listNoteTypeBadges,
  getNoteProperties,
  listNotesWithProperty,
  propertyRowValue,
  withWrittenProperties,
  type TagTypeEntry,
  type NoteTagEntry,
  type NoteTypeBadge,
  type CollectionEntry,
  type CollectionSort,
  type ListCollectionOptions,
  type CollectionValue,
} from './collections'
export {
  deriveCollectionPropertySchema,
  type CollectionPropertySchema,
  type CollectionSchemaConflict,
  type CollectionSchemaField,
} from './collection-schema'
export {
  listCollectionDefinitions,
  listReusableCollection,
  resolveCollectionDefinition,
  resolveCollectionNoteReference,
  type CollectionDefinitionResolution,
  type CollectionDiagnostic,
  type CollectionReferenceResolution,
  type ReusableCollectionResult,
} from './reusable-collections'
export {
  attachRollups,
  attachReverseRelations,
  attachTimestampColumns,
  attachFormulaColumns,
  type RollupLookup,
} from './rollups'
export {
  describeSearchFilters,
  emptySearchFilters,
  parseSearchQuery,
  type ParsedSearchQuery,
  type SearchFilterChip,
  type SearchFilters,
} from './filter-query'
export {
  searchNotes,
  searchWithFilters,
  type FilteredSearchHit,
  type FilteredSearchOptions,
  type SearchHit,
} from './filtered-search'
export { firstImageAssets } from './asset-refs'
export { looseFiles, looseFilesAffectedBy, type LooseFile, type LooseFileKind } from './loose-files'
export { filterLooseFiles, looseFileTitle, mergeFolderItems, type FolderItem } from './folder-items'
export {
  FILE_KIND_FILTERS,
  fileKindLabel,
  fileKindShowsNotes,
  filterLooseFilesByKind,
  pagesBesideNotes,
  type FileKindFilter,
} from './file-kind-filter'
export {
  rewriteLinksForTitleChange,
  rewritePathLinksForMove,
  nextAliases,
  type RenameBacklink,
  type RenameIo,
  type TitleRenameRewriteOptions,
  type TitleRenameRewriteResult,
} from './rename'

export { noteListFilterSchema, type NoteListFilter } from './note-list-filter'

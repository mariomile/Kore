import {
  lazy,
  memo,
  Suspense,
  useCallback,
  useMemo,
  useRef,
  useState,
  type ReactElement,
} from 'react'
import type { ExitBoundaryHandler, SearchStatus } from '@meowdown/core'
import type { CodeBlockRenderer } from '@meowdown/react'
import {
  detectConflictMarkers,
  displayNoteTitle,
  formatCollectionEmbedBody,
  isTemplatePath,
  openNoteTabTitle,
  parseCollectionEmbedBody,
  parseEmbedFenceBody,
  parseFrontmatter,
  splitFrontmatter,
  wikiLinkTargetForTitle,
  type EmbedHostNote,
} from '@kore/core'
import { EmbedHostContext } from '@/components/notes/embed-host-context'
import { BacklinksPanel } from '@/components/backlinks-panel'
import { WeekHeader } from '@/components/weekly/week-header'
import { parseBodyEmbeds, sameBodyEmbeds, type BodyEmbeds } from '@/components/body-embeds'
import { UnlinkedMentionsPanel } from '@/components/unlinked-mentions-panel'
import { InlineAlert } from '@/components/inline-alert'
import { NoteConflictBanner } from '@/components/note-conflict-banner'
import { ProtectedNoteView } from '@/components/protected-note-view'
import { SuggestedContactCard } from '@/components/suggested-contact-card'
import { SyncConflictNotice, ConflictProtectedSection } from '@/components/sync-conflict-notice'
import { EditorAiKeymap } from '@/editor/ai-menu/editor-ai-keymap'
import { useEditorAiMenu } from '@/editor/ai-menu/use-editor-ai-menu'
import { editorBodyWithDefaultBullet } from '@/editor/default-bullet'
import {
  registerNoteEditorHandle,
  revealNoteHeadingOnNoteScreen,
  unregisterNoteEditorHandle,
} from '@/editor/editor-handle-registry'
import { markModeFromSyntax } from '@/editor/mark-mode'
import { MermaidDiagram } from '@/editor/mermaid-diagram'
import { NoteEditor, type NoteEditorHandle } from '@/editor/note-editor'
import { useResourceCollection } from '@/editor/use-resource-collection'
import { resolveAssetFileLink, useAssetPersistence } from '@/editor/use-asset-persistence'
import { LinkPeek, type LinkPeekRequest } from '@/components/link-peek'
import { useAssetOpener } from '@/hooks/use-asset-opener'
import { useEditorAutocomplete } from '@/editor/use-editor-autocomplete'
import { useNotePaneDocument } from '@/components/use-note-pane-document'
import { useNoteTypedPropertiesPending } from '@/lib/tags/use-note-typed-properties'
import { TagActionsMenu } from '@/editor/tag-actions-menu'
import { useTagActions } from '@/editor/use-tag-actions'
import { AutocompleteBlurDismiss } from '@/editor/autocomplete-blur-dismiss'
import { BlockDragHaptics } from '@/editor/block-drag-haptics'
import { BlockSwipeGestures } from '@/editor/block-swipe'
import { PageBlocks } from '@/editor/page-blocks'
import { CalloutHighlighter } from '@/editor/callout-highlighter'
import { CollectionFenceGuard } from '@/editor/collection-fence-guard'
import { LineAuthorShading } from '@/editor/line-author-shading'
import { AgentLiveShading } from '@/editor/agent-live-shading'
import { AgentShowHighlight } from '@/editor/agent-show-highlight'
import { LinkPreviewCards } from '@/editor/link-preview-cards'
import { VaultMedia } from '@/editor/vault-media'
import { IframeCards } from '@/editor/iframe-cards'
import { NoteTitleIcon } from '@/editor/note-title-icon'
import { NoteArrival, arrivesWhole } from '@/editor/note-arrival'
import { NoteInlineTitle } from '@/editor/note-inline-title'
import { useInlineTitleRename } from '@/editor/use-inline-title-rename'
import { BlockIds } from '@/editor/block-ids'
import { BlockZoom } from '@/editor/block-zoom'
import { HeadingFolds } from '@/editor/heading-folds'
import { FocusModeEditor } from '@/editor/focus-mode-editor'
import { MoveBranch } from '@/editor/move-branch-picker'
import { EditorNoteProperties } from '@/editor/editor-note-properties'
import { conflictWritePath } from '@/hooks/use-periodic-note-seed'
import { useNoteRow } from '@/hooks/use-note-row'
import { useCalloutSlashItems } from '@/editor/use-callout-slash-items'
import { useCollectionSlashItems } from '@/editor/use-collection-slash-items'
import { useEmbedSlashItems } from '@/editor/use-embed-slash-items'
import { usePageSlashItems } from '@/editor/use-page-slash-items'
import { useTemplateSlashItems } from '@/editor/use-template-slash-items'
import { EmbeddedBase } from '@/components/notes/embedded-base'
import { EmbedFence } from '@/components/notes/embed-fence'
import { LinkLayoutMenu } from '@/editor/link-layout-menu'
import { LinkMentions } from '@/editor/link-mentions'
import { YouTubePreviews } from '@/editor/youtube-previews'
import { LinkPasteLooks } from '@/editor/link-paste-looks'
import { EmbeddedNote } from '@/components/notes/embedded-note'
import { NoteAppearance } from '@/components/notes/note-appearance'
import { useNoteAppearanceEdit } from '@/components/notes/use-note-appearance-edit'
import { useMarkdownLinkNavigation } from '@/editor/use-markdown-link-navigation'
import { useWikiLinkNavigation } from '@/editor/use-wiki-link-navigation'
import { useWikiLinkHoverPreview } from '@/editor/use-wiki-link-hover-preview'
import { isTouchEditorSurface } from '@/lib/platform-surface'
import { NoteVersionView } from '@/components/versions/note-version-view'
import { useVersionPreview } from '@/lib/cloud/version-preview-store'
import { CollectionFenceRemoval } from '@/editor/collection-fence-removal'
import { cn } from '@/lib/utils'
import { useGraph } from '@/providers/graph-provider'
import { useNoteSearchQuery, useNoteSearchReport } from '@/providers/note-find-provider'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'
import { useEntryCaret } from '@/editor/use-entry-caret'

// A ```collection fence draws a table, board or calendar: the All Notes view
// machinery. Only notes that embed one need it, so it loads with the first
// such fence instead of on every launch.
const EmbeddedCollection = lazy(() =>
  import('@/components/notes/embedded-collection').then((module) => ({
    default: module.EmbeddedCollection,
  })),
)

export interface NotePaneProps {
  /** Graph-relative path of the note to edit. */
  path: string
  /**
   * Request lazy creation. The pane permits it only for daily notes and the
   * explicit new-note ULID route; arbitrary missing paths fail closed.
   */
  lazy?: boolean
  /** Focus the editor when it mounts (the navigated-to day/note). */
  autoFocus?: boolean
  /**
   * Where the caret lands when {@link autoFocus} applies: the top (default —
   * the end of a note's `#` title line, so a seeded new note's empty H1 takes
   * the typing; the document start of a daily or weekly note, or of a note
   * with no title line) or the end of the note's content (append-style
   * capture, e.g. the mobile daily double-tap).
   */
  autoFocusSelection?: 'start' | 'end'
  /**
   * Remember the caret on the history entry this pane shows, and start from
   * it when Back or Forward returns there (the note page). Only for one pane
   * per entry: the daily stream shows many days on one entry.
   */
  restoreCaret?: boolean
  /** Called once the autofocus actually happened (the editor mounted). */
  onAutoFocused?: () => void
  /**
   * Extra classes for the pane root in every state (loading, error,
   * protected, editing). The note route uses this to make the pane a
   * stretching flex column so the editor can fill the viewport.
   */
  className?: string
  /**
   * Extra classes for the editable area (e.g. the daily stream's per-day
   * `min-h-*`). Applied to the contenteditable root, so the reserved space
   * is click-to-focus — and to the loading/error placeholders, so a pane
   * holds the same space in every state instead of collapsing and re-expanding
   * around the stream's scroll anchor while its note arrives.
   */
  editorClassName?: string
  /**
   * Horizontal gutter applied *inside* the pane's pieces — the contenteditable
   * itself plus the chrome around it (alerts, backlinks, loading/error text) —
   * rather than on the pane root. The daily stream uses this so each day's row
   * spans the pane's full width (dividers run edge to edge) while the gutter
   * stays part of the editor's click-to-focus area.
   */
  gutterClassName?: string
  /**
   * Render the built-in desktop backlinks panel below the note (default).
   * The mobile surfaces pass `false` and mount their own touch-chrome
   * `IncomingBacklinks` section over the same data layer.
   */
  showBacklinks?: boolean
  /**
   * Draw the folder breadcrumb over the title. The iPhone note screen turns
   * it off because its bar carries the path.
   */
  showBreadcrumb?: boolean
  /**
   * The daily stream's day key for this pane (omitted by non-daily callers).
   * Required for {@link registerHandle} and {@link onExitBoundary} to identify
   * which day fired.
   */
  dailyDate?: string
  /**
   * Register (or, with `null`, unregister) this pane's editor handle with the
   * daily stream, so it can move the caret here from an adjacent day. Keyed by
   * {@link dailyDate}.
   */
  registerHandle?: (date: string, handle: NoteEditorHandle | null) => void
  /**
   * The caret tried to leave this pane's top (`'up'`) / bottom (`'down'`) edge.
   * The daily stream moves focus to the adjacent day; returns `true` when it
   * did, so the editor consumes the key.
   */
  onExitBoundary?: (date: string, direction: 'up' | 'down') => boolean
  /**
   * A tapped sub page opens on the note's own screen instead of zooming in
   * place (the phone's daily carousel, whose day chrome a zoom would keep).
   */
  openPagesOnNoteScreen?: boolean
}

function NoteLoadingSkeleton(): ReactElement {
  return (
    <div
      data-testid="note-loading-skeleton"
      aria-hidden
      className="flex w-full max-w-xl flex-col gap-3"
    >
      <div className="h-7 w-2/5 rounded-md bg-text-muted/15 motion-safe:animate-pulse" />
      <div className="mt-5 flex flex-col gap-2.5">
        <div className="h-3 w-full rounded-md bg-text-muted/10 motion-safe:animate-pulse" />
        <div className="h-3 w-[94%] rounded-md bg-text-muted/10 motion-safe:animate-pulse" />
        <div className="h-3 w-[88%] rounded-md bg-text-muted/10 motion-safe:animate-pulse" />
        <div className="h-3 w-[72%] rounded-md bg-text-muted/10 motion-safe:animate-pulse" />
      </div>
    </div>
  )
}

/**
 * One open note: the editor bound to its on-disk document via the Plan 05 save
 * pipeline (debounced atomic writes, watcher-driven external reload, and a
 * non-destructive conflict prompt when an external change races unsaved edits).
 * Notes the editor can't faithfully round-trip open **protected** (read-only)
 * so a converter gap can never silently rewrite a file. Plan 06 mounts one of
 * these per day in the daily stream.
 *
 * The pane is composition only: document semantics live in
 * `useNoteDocument`/`note-session.ts`, link-click behavior in
 * `useWikiLinkNavigation`, and the banners are shared components.
 */
export function NotePaneComponent({
  path,
  lazy = false,
  autoFocus = false,
  autoFocusSelection = 'start',
  onAutoFocused,
  restoreCaret = false,
  className,
  editorClassName,
  gutterClassName,
  showBacklinks = true,
  showBreadcrumb = true,
  dailyDate,
  registerHandle,
  onExitBoundary,
  openPagesOnNoteScreen = false,
}: NotePaneProps): ReactElement {
  const { graph } = useGraph()
  const { settings } = useSettings()
  const generation = graph?.generation ?? null
  // An earlier version picked in Versions shows in place of the page; the
  // editor stays mounted (hidden) so nothing typed meanwhile is lost.
  const versionPreview = useVersionPreview(path)
  // The document session plus the lazy-create/seed policy around it — see
  // use-note-pane-document.
  // A weekly note's subject is its week (`Week 47`), drawn by WeekHeader.
  const { document, dailyNote, weeklyWeek } = useNotePaneDocument(path, generation, lazy, dailyDate)
  // Named by a date or a week, never a title: no title placeholder, no
  // icon or cover editing, no contact suggestion.
  const periodicNote = dailyNote || weeklyWeek !== null
  // A typed note's fields sit between its title and body (EditorNoteProperties
  // below): the note waits for them so they never push the body down after it
  // has appeared.
  const fieldsPending = useNoteTypedPropertiesPending(path, !dailyNote && !isTemplatePath(path))
  const { resolveImageUrl, resolveAssetOpenPath, openAsset, saveFile, resolveFileInfo, saveError } =
    useAssetPersistence(generation, path)
  const resources = useResourceCollection(generation, path, document.header, saveFile)
  const { navigate } = useRouter()
  // A file chip opens the way every vault file does (use-asset-opener.tsx).
  const { openAsset: openOrViewAsset, viewer: assetViewer } = useAssetOpener({
    resolveUrl: resolveImageUrl,
    openExternally: openAsset,
  })
  const renderWikilinkHoverCard = useWikiLinkHoverPreview({
    generation,
    graphKey: graph?.root ?? null,
    dateFormat: settings.dateFormat,
    resolveImageUrl,
    resolveAssetOpenPath,
  })
  // A force-clicked (or ⌥-clicked) `[[link]]` opens its note in a card here.
  const [peek, setPeek] = useState<LinkPeekRequest | null>(null)
  const peekLink = useCallback(
    (target: string, anchor: HTMLElement) => setPeek({ target, anchor }),
    [],
  )
  const closePeek = useCallback(() => setPeek(null), [])
  const openEmbeddedFile = useCallback(
    (href: string) => {
      const assetPath = resolveAssetOpenPath(href)
      if (assetPath !== null) {
        void openOrViewAsset(assetPath)
      }
    },
    [resolveAssetOpenPath, openOrViewAsset],
  )
  const onWikiLinkClick = useWikiLinkNavigation(generation, path, openOrViewAsset)
  const onNoteLinkClick = useMarkdownLinkNavigation(generation, path)
  const { onWikilinkSearch, onTagSearch } = useEditorAutocomplete()
  // The index's privacy flag for this note, overlay-backed so an in-app
  // "Mark as private" takes effect immediately. Null until it resolves, which
  // the link-preview gate below reads as "not known to be public".
  const noteRow = useNoteRow(path)
  // The header's "Add icon" and "Add cover" are pointer affordances for
  // regular notes: daily notes stack in a stream where every day would grow
  // them, and touch has no hover to reveal them.
  const appearanceEdit = useNoteAppearanceEdit(path, generation)
  const editableAppearance =
    appearanceEdit !== null && !periodicNote && !isTouchEditorSurface() ? appearanceEdit : null
  const onIconChange = editableAppearance?.setIcon
  // A note with a `#` title draws its icon on that line, left of the text;
  // only a title-less note keeps it above the body.
  const [titleDrawsIcon, setTitleDrawsIcon] = useState(false)
  // The tab strip's rule, so the tab and the drawn title never disagree.
  const inlineTitle = displayNoteTitle(openNoteTabTitle(path, noteRow?.title, null))
  const renameInlineTitle = useInlineTitleRename(
    path,
    generation,
    document.header,
    document.renameFile,
  )
  // A day's note is linked by its date, indexed yet or not (a day written a
  // moment ago still takes a moved block and its block links).
  const noteLinkTarget =
    dailyDate ??
    noteRow?.dailyDate ??
    (noteRow === null || noteRow.title === '' ? null : wikiLinkTargetForTitle(noteRow.title))
  const openMovedTo = useCallback(
    (movedTo: string) => navigate({ kind: 'note', path: movedTo }),
    [navigate],
  )
  // On the phone's daily carousel a page zoomed in place would stay under
  // the date, the week strip and the day's backlinks, with no Back: it never
  // reads as opened. Push the note's own screen with the page open instead,
  // as a followed `[[Note#^page-…]]` link does; Back returns to the day.
  const openPageOnItsScreen = openPagesOnNoteScreen
    ? (id: string): boolean => {
        revealNoteHeadingOnNoteScreen(path, `^${id}`)
        navigate({ kind: 'note', path })
        return true
      }
    : undefined

  const bindEditor = document.bindEditor
  const aiEditorRef = useRef<NoteEditorHandle | null>(null)
  // Find is one session per window: only the targeted note gets a query, and
  // only its status reaches the Find bar.
  const searchQuery = useNoteSearchQuery(path)
  const reportSearchStatus = useNoteSearchReport()
  const handleSearchChange = useCallback(
    (status: SearchStatus) => reportSearchStatus(path, status),
    [path, reportSearchStatus],
  )
  // The registry entry this pane made, so unmount removes exactly it (a
  // remount of the same path may already have re-registered).
  const registeredHandle = useRef<{
    path: string
    handle: NoteEditorHandle
  } | null>(null)
  // The `/` menu's template rows insert into this pane's own editor, read
  // through the registry ref at select time (a late resolve after the pane
  // unmounted must insert nowhere rather than somewhere stale).
  const getEditor = useCallback(() => registeredHandle.current?.handle ?? null, [])
  const templateSlashItems = useTemplateSlashItems(getEditor, path)
  const collectionSlashItems = useCollectionSlashItems(getEditor)
  const calloutSlashItems = useCalloutSlashItems(getEditor)
  const embedSlashItems = useEmbedSlashItems(getEditor)
  const pageSlashItems = usePageSlashItems(getEditor)
  const onSlashMenuSearch = useCallback(
    async (query: string) => [
      ...(await pageSlashItems(query)),
      ...(await collectionSlashItems(query)),
      ...(await calloutSlashItems(query)),
      ...(await embedSlashItems(query)),
      ...(await templateSlashItems(query)),
    ],
    [pageSlashItems, collectionSlashItems, calloutSlashItems, embedSlashItems, templateSlashItems],
  )
  // The embeds under the body: the typed ones while this session's seed is
  // unchanged, otherwise the snapshot's (a new session or an external
  // reload). Typing lands in state only when the embeds themselves change:
  // a state write per keystroke would re-render the pane, and the editor
  // under it, on every key.
  const seedEmbeds = useMemo(
    () => parseBodyEmbeds(document.initialContent),
    [document.initialContent],
  )
  const [typedEmbeds, setTypedEmbeds] = useState<{
    embeds: BodyEmbeds
    epoch: number
    seed: string
  } | null>(null)
  const { transclusions: noteTransclusions, bases: baseEmbeds } =
    typedEmbeds !== null &&
    typedEmbeds.epoch === document.sessionEpoch &&
    typedEmbeds.seed === document.initialContent
      ? typedEmbeds.embeds
      : seedEmbeds
  const showTypedEmbeds = useCallback(
    (markdown: string) => {
      const next = parseBodyEmbeds(markdown)
      const epoch = document.sessionEpoch
      const seed = document.initialContent
      setTypedEmbeds((current) => {
        const shown =
          current !== null && current.epoch === epoch && current.seed === seed
            ? current.embeds
            : seedEmbeds
        return sameBodyEmbeds(shown, next) ? current : { embeds: next, epoch, seed }
      })
    },
    [document.sessionEpoch, document.initialContent, seedEmbeds],
  )
  const handleEditorChange = useCallback(
    (markdown: string) => {
      showTypedEmbeds(markdown)
      document.onEditorChange(markdown)
    },
    [document, showTypedEmbeds],
  )
  // Typing hands the session a reader, not the markdown: it serializes the
  // note once typing pauses, and the embeds below the editor follow then.
  const handleEditorDirtied = useCallback(
    (read: () => string | null) => {
      document.onEditorDirtied(() => {
        const markdown = read()
        if (markdown !== null) {
          showTypedEmbeds(markdown)
        }
        return markdown
      })
    },
    [document, showTypedEmbeds],
  )
  const {
    menu: tagMenu,
    closeMenu: closeTagMenu,
    onTagClick,
    openTag,
    convertLineToNote,
  } = useTagActions(path, getEditor, handleEditorChange)
  const entryCaret = useEntryCaret(restoreCaret)
  const handleRef = useCallback(
    (handle: NoteEditorHandle | null) => {
      bindEditor(handle)
      aiEditorRef.current = handle
      if (handle === null) {
        if (registeredHandle.current !== null) {
          // The handle is still live here: the editor detaches it before it
          // goes away.
          entryCaret.save(registeredHandle.current.path, registeredHandle.current.handle)
          unregisterNoteEditorHandle(registeredHandle.current.path, registeredHandle.current.handle)
          registeredHandle.current = null
        }
      } else {
        registerNoteEditorHandle(path, handle, !openPagesOnNoteScreen)
        registeredHandle.current = { path, handle }
      }
      if (dailyDate !== undefined) {
        registerHandle?.(dailyDate, handle)
      }
      if (handle && autoFocus) {
        // By default the caret lands where it was left on this history entry
        // (Back returning to the note) or after the title — for a seeded new
        // note that is the empty H1, so typing names the note. An `end`
        // selection moves it (and the scroll) to the note's content end.
        handle.focus()
        if (autoFocusSelection === 'end') {
          handle.setSelection('end')
        } else {
          const caret = entryCaret.saved(path) ?? (periodicNote ? null : 'title-end')
          if (caret !== null) {
            handle.placeArrivalCaret?.(caret)
          }
        }
        onAutoFocused?.()
      }
    },
    [
      entryCaret,
      periodicNote,
      bindEditor,
      path,
      dailyDate,
      registerHandle,
      autoFocus,
      autoFocusSelection,
      onAutoFocused,
      openPagesOnNoteScreen,
    ],
  )

  const aiMenu = useEditorAiMenu({
    path,
    sessionEpoch: document.sessionEpoch,
    editorRef: aiEditorRef,
  })

  const handleExitBoundary: ExitBoundaryHandler | undefined = useMemo(() => {
    if (!dailyDate || !onExitBoundary) {
      return
    }
    return ({ direction }) => {
      return onExitBoundary(dailyDate, direction)
    }
  }, [dailyDate, onExitBoundary])

  // The note a collection fence sits in, for its `key = this` filters.
  const embedHost = useMemo<EmbedHostNote>(
    () => ({ path, linkTarget: noteLinkTarget }),
    [path, noteLinkTarget],
  )
  // Remote embeds render nothing in a private note.
  const privateNote = useMemo(
    () => parseFrontmatter(splitFrontmatter(document.header).raw).data.private === true,
    [document.header],
  )
  const renderCodeBlock = useCallback<CodeBlockRenderer>(
    ({ language, code, updateCode }) => {
      if (language === 'mermaid') {
        return <MermaidDiagram code={code} />
      }
      if (language === 'embed') {
        const block = parseEmbedFenceBody(code)
        return block === null ? null : <EmbedFence block={block} privateNote={privateNote} />
      }
      if (language !== 'collection') {
        return null
      }
      const embed = parseCollectionEmbedBody(code)
      if (embed === null) {
        return null
      }
      return (
        <EmbedHostContext value={embedHost}>
          <CollectionFenceRemoval>
            {(remove) => (
              <Suspense fallback={null}>
                <EmbeddedCollection
                  embed={embed}
                  onChange={(updatedEmbed) => updateCode(formatCollectionEmbedBody(updatedEmbed))}
                  // Touch has no block grip to delete the fence with; desktop
                  // keeps its grip menu and Backspace on the selected block.
                  onRemove={isTouchEditorSurface() ? remove : undefined}
                />
              </Suspense>
            )}
          </CollectionFenceRemoval>
        </EmbedHostContext>
      )
    },
    [embedHost, privateNote],
  )

  if (document.status === 'loading' || fieldsPending) {
    // Keep fast local reads invisible; a genuinely slow read gets a layout
    // skeleton instead of collapsing the editor's reserved space.
    return (
      <div
        role="status"
        aria-label="Opening note"
        className={cn(
          'kore-note-loading flex flex-col px-1 py-2',
          gutterClassName,
          editorClassName,
          className,
        )}
      >
        <NoteLoadingSkeleton />
      </div>
    )
  }

  if (document.status === 'error') {
    return (
      <div
        role="alert"
        className={cn('px-1 py-2 text-sm text-danger', gutterClassName, editorClassName, className)}
      >
        Couldn’t open {path}: {document.error}
      </div>
    )
  }

  if (document.protected) {
    // Sync-conflicted notes land here (the session gates on the markers), so the
    // conflict notice — with its raw-text resolution actions — leads the
    // view, and the file renders with each block's sides color-coded instead
    // of the generic read-only dump (whose converter-gap alert would only
    // double up on the conflict explanation).
    const conflicted = detectConflictMarkers(document.initialContent)
    return (
      <div className={cn(gutterClassName, className)}>
        <NoteAppearance
          source={document.header}
          resolveImageUrl={resolveImageUrl}
          gutterClassName={gutterClassName}
        />
        {conflicted ? (
          <ConflictProtectedSection
            path={conflictWritePath(path, { missing: document.missing })}
            content={document.initialContent}
          />
        ) : (
          <>
            <SyncConflictNotice path={path} className="mb-4" />
            <ProtectedNoteView content={document.initialContent} />
          </>
        )}
        {showBacklinks ? (
          <>
            <BacklinksPanel path={path} />
            {!dailyNote ? <UnlinkedMentionsPanel path={path} /> : null}
          </>
        ) : null}
      </div>
    )
  }

  // A note that opens with an empty body starts on an empty bullet when the
  // setting is on (old Reflect's every-note default). The seed only changes what
  // the editor shows; persistence is untouched, so a not-yet-created daily
  // placeholder stays uncreated until the user types — see `default-bullet.ts`.
  const editorSeed = editorBodyWithDefaultBullet(
    document.initialContent,
    settings.editorDefaultBullet,
  )

  return (
    <div
      {...arrivesWhole}
      className={cn(
        'group/note relative',
        versionPreview !== null && '[&>*:not(.kore-version-view)]:hidden',
        className,
      )}
      aria-label={`Editing ${path}`}
    >
      {versionPreview === null ? null : (
        <NoteVersionView
          preview={versionPreview}
          touch={isTouchEditorSurface()}
          gutterClassName={gutterClassName}
        />
      )}
      {weeklyWeek !== null ? (
        <div className={gutterClassName}>
          <WeekHeader week={weeklyWeek} />
        </div>
      ) : null}

      <NoteAppearance
        source={document.header}
        resolveImageUrl={resolveImageUrl}
        gutterClassName={gutterClassName}
        showIcon={!titleDrawsIcon}
        onIconChange={onIconChange}
        onCoverChange={editableAppearance?.setCover}
        uploadCover={editableAppearance === null ? undefined : saveFile}
        onCoverPositionChange={editableAppearance?.setCoverPosition}
        breadcrumbPath={periodicNote || !showBreadcrumb ? undefined : path}
        flushCover={weeklyWeek === null}
      />

      <div className={gutterClassName}>
        {document.error !== null ? (
          <InlineAlert tone="error" className="mb-4">
            Saving failed: {document.error}. Your edits are kept in the editor and the next
            successful save will persist them.
          </InlineAlert>
        ) : null}

        {saveError !== null ? (
          <InlineAlert tone="error" className="mb-4">
            Couldn’t save the {saveError.kind === 'image' ? 'pasted image' : 'file'}:{' '}
            {saveError.message}. It was not added to the note.
          </InlineAlert>
        ) : null}

        {document.conflict !== null ? (
          <NoteConflictBanner
            onKeepMine={document.keepMine}
            onLoadTheirs={document.loadTheirs}
            onKeepBoth={document.keepBoth}
          />
        ) : null}

        <SyncConflictNotice path={path} className="mb-4" />

        {/* Periodic notes are date- or week-titled, so a contact can never match one —
            the hook gates on it, and skipping the mount keeps the stream lean.
            Keyed by path: a note switch must not carry one card's busy/error
            state into the next note's card. */}
        {!periodicNote ? <SuggestedContactCard key={path} path={path} /> : null}
      </div>

      <NoteEditor
        // X / YouTube embed cards fetch from those hosts: public notes only,
        // and they wait while the privacy flag is unknown.
        embedsAllowed={noteRow === null ? undefined : !noteRow.isPrivate}
        // Keyed on the session, not the path: a rename retargets the live
        // session under a new filename (Plan 17), and remounting the editor
        // for that would throw away the cursor mid-thought.
        key={document.sessionEpoch}
        initialContent={editorSeed}
        onDocChanged={handleEditorDirtied}
        markMode={markModeFromSyntax(settings.editorMarkdownSyntax)}
        spellCheck={settings.editorSpellCheck}
        searchQuery={searchQuery}
        onSearchChange={handleSearchChange}
        renderCodeBlock={renderCodeBlock}
        smoothCaretAnimation={settings.editorSmoothCaretAnimation}
        timeFormat={settings.timeFormat}
        dateFormat={settings.dateFormat}
        openLinksInApp={settings.browserOpenLinksInApp}
        bulletAfterHeading={settings.editorBulletAfterHeading}
        // The grip drag-reorders blocks and the "+" inserts a paragraph below.
        blockHandle={true}
        resolveImageUrl={resolveImageUrl}
        resolveAssetOpenPath={resolveAssetOpenPath}
        openAsset={openOrViewAsset}
        saveFile={resources.saveFile}
        onUrlPaste={resources.saveUrl}
        // Claims `assets/…` links (what saveFile inserts for a dropped
        // non-image file) so they render as file pills, sized by
        // resolveFileInfo.
        resolveFileLink={resolveAssetFileLink}
        resolveFileInfo={resolveFileInfo}
        onWikiLinkClick={onWikiLinkClick}
        onNoteLinkClick={onNoteLinkClick}
        {...(generation !== null && !isTouchEditorSurface()
          ? // The peek replaces the hover card while it is open.
            {
              ...(peek === null ? { renderWikilinkHoverCard } : {}),
              onWikiLinkPeek: peekLink,
            }
          : {})}
        onTagClick={onTagClick}
        onWikilinkSearch={onWikilinkSearch}
        onTagSearch={onTagSearch}
        {...(aiMenu.onSelectionMenuSearch !== undefined
          ? { onSelectionMenuSearch: aiMenu.onSelectionMenuSearch }
          : {})}
        pendingReplacementActions={aiMenu.pendingReplacementActions}
        onPendingReplacementResolve={aiMenu.onPendingReplacementResolve}
        onSlashMenuSearch={onSlashMenuSearch}
        // Periodic notes carry no title semantics (the date or week is their subject),
        // so an empty leading H1 there is just an empty heading.
        {...(periodicNote ? {} : { titlePlaceholder: 'Untitled' })}
        // `kore-note-surface` opts this primary editor into the reading
        // text size (Settings → Editor); compact MarkdownView previews that
        // also carry `kore-editor` keep their own context size.
        className={cn('kore-note-surface', gutterClassName, editorClassName)}
        handleRef={handleRef}
        onExitBoundary={handleExitBoundary}
      >
        {/* A row page's fields sit directly under its editable title. Daily
            notes are a stream, so a typed tag mention grows no field header. */}
        {!dailyNote ? (
          <EditorNoteProperties
            path={path}
            {...(gutterClassName !== undefined ? { className: gutterClassName } : {})}
          />
        ) : null}
        <EditorAiKeymap onTrigger={aiMenu.openMenu} />
        <CalloutHighlighter />
        <CollectionFenceGuard />
        <BlockZoom />
        {graph === null ? null : <HeadingFolds vault={graph.root} path={path} />}
        <FocusModeEditor />
        <BlockIds linkTarget={noteLinkTarget} />
        <MoveBranch
          notePath={path}
          linkTarget={noteLinkTarget}
          generation={generation}
          openNote={openMovedTo}
        />
        {/* Fetching a link's preview reaches the linked host, so a private
            note previews nothing — and an unresolved row counts as private,
            the same fail-closed rule the AI menu applies. */}
        <LinkPreviewCards enabled={noteRow?.isPrivate === false} />
        <LinkMentions enabled={noteRow?.isPrivate === false} />
        <YouTubePreviews />
        <VaultMedia resolveUrl={resolveImageUrl} openFile={openEmbeddedFile} />
        <IframeCards />
        <LinkLayoutMenu />
        <LinkPasteLooks />
        {/* A note named only by its file or its frontmatter `title:` still
            opens under its name, and renames there. Periodic notes are
            titled by their date. */}
        {!periodicNote ? (
          <NoteInlineTitle
            title={inlineTitle}
            indexedName={noteRow?.title ?? null}
            rename={renameInlineTitle}
          />
        ) : null}
        <NoteTitleIcon
          header={document.header}
          resolveImageUrl={resolveImageUrl}
          onIconChange={onIconChange}
          onTitle={setTitleDrawsIcon}
        />
        <LineAuthorShading
          enabled={settings.editorLineAuthors}
          path={path}
          generation={generation}
          header={document.header}
        />
        <AgentLiveShading path={path} />
        <AgentShowHighlight path={path} />
        {/* Touch only: the gutter grip is pointer-only and pinned off there,
            so the sideways swipe is the only block-structure gesture a thumb
            has. */}
        {isTouchEditorSurface() ? (
          <BlockSwipeGestures onAskAi={aiMenu.openMenu} dateFormat={settings.dateFormat} />
        ) : null}
        {/* Pointer only: the grip drag knocks the trackpad as it snaps. */}
        {isTouchEditorSurface() ? null : <BlockDragHaptics />}
        {/* Every surface: a sub page reads as a card, a tap zooms into it. */}
        <PageBlocks
          {...(openPageOnItsScreen !== undefined ? { onOpenPage: openPageOnItsScreen } : {})}
        />
        {/* Touch only: closing the keyboard blurs the editor, and an open
            [[ / slash menu must not outlive it (pointer users dismiss it by
            clicking outside). */}
        {isTouchEditorSurface() ? <AutocompleteBlurDismiss /> : null}
        <NoteArrival />
      </NoteEditor>

      <TagActionsMenu
        state={tagMenu}
        onClose={closeTagMenu}
        onOpenTag={openTag}
        onConvert={() => {
          void convertLineToNote()
        }}
      />

      {noteTransclusions.length > 0 ? (
        <div className={gutterClassName}>
          {noteTransclusions.map((embed, index) => (
            <EmbeddedNote
              key={`${embed.target}:${embed.heading ?? ''}:${index}`}
              embed={embed}
              sourcePath={path}
              resolveImageUrl={resolveImageUrl}
            />
          ))}
        </div>
      ) : null}

      {baseEmbeds.length > 0 ? (
        <div className={gutterClassName}>
          {baseEmbeds.map((embed, index) => (
            <EmbeddedBase key={`${embed.target}:${embed.view ?? ''}:${index}`} embed={embed} />
          ))}
        </div>
      ) : null}

      {showBacklinks ? (
        <div className={gutterClassName}>
          <BacklinksPanel path={path} />
          {!dailyNote ? <UnlinkedMentionsPanel path={path} /> : null}
        </div>
      ) : null}

      {assetViewer}
      {peek !== null ? <LinkPeek key={peek.target} request={peek} onClose={closePeek} /> : null}
    </div>
  )
}

export const NotePane = memo(NotePaneComponent)

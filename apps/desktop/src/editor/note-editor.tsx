import {
  useCallback,
  useEffect,
  useImperativeHandle,
  useInsertionEffect,
  useLayoutEffect,
  useRef,
  type ReactElement,
  type ReactNode,
  type Ref,
} from 'react'
import { resourceUrl, errorMessage, type DateFormat, type TimeFormat } from '@kore/core'
import { docToMarkdown } from '@meowdown/core'
import { inlineImageUrl } from './preview-image-url'
import { DateChips } from './date-chips'
import { togglePageAtCaret } from './page-block-commands'
import { replaceKeepingSelection } from './keep-selection'
import { placeArrivalCaret, type ArrivalCaret } from './arrival-caret'
import { usePostEmbedResolvers } from './use-post-embed-resolvers'
import type {
  AcceptPendingReplacementOptions,
  ExitBoundaryHandler,
  FileClickHandler,
  FileInfoResolver,
  FileLinkResolver,
  InsertMarkdownOptions,
  MarkMode,
  SearchStatus,
  StartPendingReplacementOptions,
  TagClickPayload,
  WikilinkHoverHit,
} from '@meowdown/core'
import {
  MeowdownEditor,
  WikilinkHoverCard,
  type CodeBlockRenderer,
  type EditorHandle,
  type PendingReplacementResolveHandler,
  type SelectionJSON,
  type SelectionMenuSearchHandler,
  type SlashMenuSearchHandler,
  type TagSearchHandler,
  type WikilinkSearchHandler,
} from '@meowdown/react'
import { EditorInputTraits } from '@/editor/editor-input-traits'
import { FocusedEditorTracker } from './focused-editor'
import { RestingPointerGuard } from './pointer-hover'
import { SelectionShape } from './selection-shape'
import { BlockActionToolbar } from '@/editor/block-action-toolbar'
import { LinkPicker } from '@/editor/link-picker'
import type { LinkPeekHandler } from '@/editor/link-selection'
import { FormattingToolbarBridge } from '@/editor/formatting-toolbar-bridge'
import {
  IMAGE_LIGHTBOX_TRANSITION_NAME,
  ImageLightbox,
  type LightboxImage,
} from '@/editor/image-lightbox'
import {
  isOpenableExternalUrl,
  openExternalUrl,
  preferOsBrowser,
} from '@/editor/open-external-link'
import { isTouchEditorSurface } from '@/lib/platform-surface'
import { useLightboxTransition } from '@/editor/use-lightbox-transition'
import { isDeepLinkUrl } from '@/lib/deep-links/parse'
import { useFollowDeepLink } from '@/lib/deep-links/use-follow-deep-link'
import { cn } from '@/lib/utils'
import { resolveWikiEmbed } from '@/editor/resolve-wiki-embed'
import { findBlockId, revealBlockId } from '@/editor/block-id-plugin'
import { canZoom } from '@/editor/block-zoom-state'
import { resolveWikilink } from '@/editor/resolve-wikilink'
import { playMomentInNote } from '@/editor/youtube-previews'
import { releaseBootSplash } from '@/lib/boot-splash'
import { markLaunch } from '@/lib/launch-timing'

type WikilinkHoverRenderer = (hit: WikilinkHoverHit) => ReactNode | Promise<ReactNode>

/**
 * Meowdown's `revealHeading` moves the caret to the heading, but its scroll
 * starts from the DOM selection, which sits outside an editor that has no
 * focus (a link followed on mobile, or before the arrival autofocus), so the
 * note's scroll container never moves. Scroll the heading element itself, to
 * the top of the view the way Obsidian lands on a linked heading.
 */
function revealHeading(
  handle: EditorHandle | null,
  fragment: string,
  options: { readonly asScreen?: boolean } = {},
): boolean {
  if (fragment.startsWith('^')) {
    // A block reference (`[[Note#^id]]`, Plan 33 C3) names a line, not a heading.
    const view = handle?.editor?.view
    if (view === undefined) return false
    const id = fragment.slice(1)
    if (canZoom(view.state) || findBlockId(view.state.doc, id) === null) {
      return revealBlockId(view, id, options)
    }
    // A note's own plugins (the zoom a sub page opens in) mount a moment
    // after its editor: a page revealed as the note's screen arrives would
    // lose its zoom. Wait for them, a second at most.
    let frames = 60
    const reveal = (): void => {
      if (view.isDestroyed) return
      if (canZoom(view.state) || frames-- <= 0) revealBlockId(view, id, options)
      else requestAnimationFrame(reveal)
    }
    requestAnimationFrame(reveal)
    return true
  }
  if (handle?.revealHeading(fragment) !== true) {
    return false
  }
  const view = handle.editor?.view
  if (view !== undefined) {
    const { node } = view.domAtPos(view.state.selection.head)
    const element = node instanceof Element ? node : node.parentElement
    element?.closest('h1, h2, h3, h4, h5, h6')?.scrollIntoView({ block: 'start' })
  }
  return true
}

const TAG_LINE_MARKER = 'KORE-TAG-LINE-6F4C0D8A'

function tagLineIndex(
  handle: EditorHandle | null,
  event: MouseEvent | KeyboardEvent,
): number | null {
  const editor = handle?.editor
  if (handle === null || editor === undefined) {
    return null
  }
  const source = handle.getMarkdown()
  const { view } = editor
  if (source.includes(TAG_LINE_MARKER) || docToMarkdown(view.state.doc) !== source) {
    return null
  }
  let position = view.state.selection.from
  if (event instanceof MouseEvent && event.target instanceof HTMLElement) {
    const tag = event.target.closest('.md-tag')
    if (tag === null || !view.dom.contains(tag)) {
      return null
    }
    try {
      position = view.posAtDOM(tag, 0)
    } catch {
      return null
    }
  }
  try {
    const markedSource = docToMarkdown(view.state.tr.insertText(TAG_LINE_MARKER, position).doc)
    if (markedSource.replace(TAG_LINE_MARKER, '') !== source) {
      return null
    }
    const lines = markedSource.split('\n')
    const index = lines.findIndex((line) => line.includes(TAG_LINE_MARKER))
    return index === -1 ? null : index
  } catch {
    return null
  }
}

/**
 * Kore's note editor: a thin wrapper over `@meowdown/react`'s
 * `<MeowdownEditor>`. meowdown owns the editing surface (wiki-link clicks,
 * image rendering/persistence, headings, placeholder, the `[[` menu); this
 * wrapper only adapts Kore's prop shapes and exposes the imperative handle
 * the document pipeline binds to.
 *
 * The component is **uncontrolled**: `initialContent` is read once. Showing a
 * different note or reloading after an external change goes through the
 * imperative {@link NoteEditorHandle} (or a remount via `key`), never a prop
 * change. `setMarkdown` is silent (meowdown does not fire `onDocChange` for a
 * programmatic replacement), so an external reload never loops back as an edit.
 */

/** Imperative surface for note switching, reload, and save flushes. */
export interface NoteEditorHandle {
  /**
   * Reconcile pending native input, then serialize the current document to
   * Markdown. If reconciliation changes the document, `onChange` may run
   * synchronously before this method returns.
   */
  getMarkdown(): string
  /** Replace the document (note switch / external reload). */
  setMarkdown(markdown: string): void
  /**
   * Insert a parsed markdown fragment at the cursor as one undoable edit —
   * how commands add content to the focused note (Insert template…,
   * Attach file…). An active selection collapses first and is never deleted:
   * these are host-initiated inserts, not pastes. Unlike {@link setMarkdown},
   * this fires `onChange`, so the insertion flows into the save pipeline like
   * typing. Empty/whitespace-only markdown is a no-op.
   */
  insertMarkdown(markdown: string, options?: InsertMarkdownOptions): void
  focus(): void
  /**
   * Return the current editor selection. Positions belong to this mounted
   * editor and can be restored after a host dialog temporarily takes focus.
   */
  getSelection?(): SelectionJSON
  /** Restore an exact selection, or move the caret to a document edge. */
  setSelection(selection: SelectionJSON | 'start' | 'end'): void
  /**
   * Put the caret where a note page opening focused wants it: a selection
   * saved on a history entry (clamped to the current document), or the end of
   * the title line. See `arrival-caret.ts`.
   */
  placeArrivalCaret?(caret: ArrivalCaret): void
  /**
   * Move the caret to the text under a viewport point, as a click there
   * would. False when the point is not over this editor. For a press that
   * arrived before the editor existed (a daily day still drawn as static
   * text, which lays out the same).
   */
  setSelectionAtPoint?(x: number, y: number): boolean
  /** The current selection's text (blocks separated by blank lines). */
  getSelectedText(): string
  /** Open the selection AI menu (no-op on an empty selection). */
  openSelectionMenu(): void
  /** Stage a pending replacement over a range; false when the range is invalid. */
  startPendingReplacement(options: StartPendingReplacementOptions): boolean
  /** Append streamed text to the staged replacement's preview. */
  appendPendingReplacementText(text: string): void
  /** Apply the staged replacement as one edit; `mode` overrides its placement. */
  acceptPendingReplacement(options?: AcceptPendingReplacementOptions): void
  /** Clear the staged replacement without touching the document. */
  discardPendingReplacement(): void
  /** Select the next find match, wrapping at the document end. */
  findNext(): void
  /** Select the previous find match, wrapping at the document start. */
  findPrevious(): void
  /** Undo the latest editor transaction. */
  undo(): void
  /** Redo the latest undone editor transaction. */
  redo(): void
  /**
   * Turn the caret's block into a page, or a page back into a block (the
   * `/` menu's Page row). Returns why it could not, or null.
   */
  togglePage?(): string | null
  /**
   * Move the caret to the heading a link fragment names (text or slug), or to
   * the line a `^id` fragment names, and scroll it into view; false when the
   * note has no such heading or line.
   */
  revealHeading?(fragment: string, options?: { readonly asScreen?: boolean }): boolean
}

interface NoteEditorProps {
  /** Initial markdown, read only on first render (uncontrolled). */
  initialContent: string
  /** Called with the current markdown whenever the user edits the document. */
  onChange?: (markdown: string) => void
  /**
   * Called instead of {@link NoteEditorProps.onChange} on every edit, with a
   * function that serializes the document when the caller needs it (`null`
   * once this editor is gone). Serializing a long note costs milliseconds,
   * so a caller that can wait reads it once typing pauses.
   */
  onDocChanged?: (read: () => string | null) => void
  /** How markdown syntax characters are shown. */
  markMode?: MarkMode
  /** Whether the browser underlines misspelled words (default on). */
  spellCheck?: boolean
  /** Whether the caret animates between positions (default on). */
  smoothCaretAnimation?: boolean
  /**
   * Clock format for the time the `/now` slash command inserts (the
   * `timeFormat` setting). Defaults to `12h`.
   */
  timeFormat?: TimeFormat
  /**
   * How dates in the text read as chips (the user's `dateFormat` setting).
   * Defaults to `mdy`.
   */
  dateFormat?: DateFormat
  /**
   * Whether web links open in the in-app browser (the `browserOpenLinksInApp`
   * setting). Alt-click always does the opposite. Defaults to `true`.
   */
  openLinksInApp?: boolean
  /**
   * Whether Enter at the end of a heading starts a bullet on the next line
   * (the `editorBulletAfterHeading` setting). Off by default.
   */
  bulletAfterHeading?: boolean
  /**
   * Whether to show meowdown's per-block gutter handle: a grip to drag-reorder
   * blocks and a "+" to insert a paragraph below. Off by default. The main note
   * editor opts in; one-line surfaces like the inline task editor leave it off so
   * no stray grip appears beside them. Always off on the touch surface, which
   * has no hover to reveal the grip.
   */
  blockHandle?: boolean
  /** Resolve an image `![…](…)` source to a displayable URL; unresolved images are skipped. */
  resolveImageUrl?: (src: string) => string | null
  /**
   * Whether X post and YouTube embeds may fetch their card data: `true` for a
   * note known to be public, `false` for a private one, `undefined` while the
   * host does not know yet (cards wait). Fetching reaches X or YouTube, so the
   * default is closed: those cards render as unavailable.
   */
  embedsAllowed?: boolean | undefined
  /**
   * Vet a source (an image `src` or a link `href`) as a graph-relative asset
   * path for {@link openAsset}. Returns null for remote or unsafe sources.
   */
  resolveAssetOpenPath?: (src: string) => string | null
  /** Open a vetted graph-relative asset path in the OS default application. */
  openAsset?: (path: string) => Promise<void> | void
  /**
   * Persist a pasted/dropped file (any kind) and return its markdown
   * destination, or null to decline. meowdown inserts `![](dest)` for images
   * and `[name](dest)` for everything else.
   */
  saveFile?: (file: File) => Promise<string | null>
  /** Observe a standalone URL paste without changing the editor paste behavior. */
  onUrlPaste?: (url: string) => void
  /**
   * Claim a `[label](url)` link as a file attachment, rendered as an inline
   * file pill instead of a plain link. Clicking a pill routes through the
   * same href handling as a link click (asset opener, deep links, OS
   * opener). Must be pure; read once on first render, like `initialContent`.
   */
  resolveFileLink?: FileLinkResolver
  /** Resolve the file size a rendered file pill shows next to its name. */
  resolveFileInfo?: FileInfoResolver
  /**
   * Click on a `[[wiki link]]`. `openInSplit` comes from the originating
   * click (or the Mod-Enter key press that followed the link) holding
   * ⌘/Ctrl: the host opens the target in the pane beside this one.
   */
  onWikiLinkClick?: (options: { target: string; openInSplit: boolean }) => void
  /**
   * Click on a rendered Markdown link whose href is graph-local (scheme-less
   * and not an asset): a note link like `[Plan](./Plan.md)`. Receives the
   * authored href; the handler owns source-relative resolution.
   */
  onNoteLinkClick?: (options: { href: string; openInSplit: boolean }) => void
  /**
   * Resolve the passive body of Meowdown's editor-scoped wiki-link hover
   * card. Resolving `null` (missing, ambiguous, or unavailable targets)
   * renders no card. Must be a stable function: a new identity re-runs the
   * resolution for the currently hovered link.
   */
  renderWikilinkHoverCard?: WikilinkHoverRenderer
  /** Peeks the note a force-clicked (or ⌥-clicked) `[[link]]` names (Mac). */
  onWikiLinkPeek?: LinkPeekHandler
  /**
   * Click on an inline `#tag`. The tag name arrives without the leading `#`,
   * plus the originating click/key `event` — hosts that need a click-anchored
   * menu (e.g. a daily note's "turn into a note") position from it. The
   * zero-based body `lineIndex` identifies the physical Markdown line; `null`
   * safely disables line-specific actions when the editor cannot map it.
   */
  onTagClick?: (tag: string, event: MouseEvent | KeyboardEvent, lineIndex: number | null) => void
  /** Search notes for the `[[` autocomplete menu. */
  onWikilinkSearch?: WikilinkSearchHandler
  /** Search tags for the `#` autocomplete menu. */
  onTagSearch?: TagSearchHandler
  /**
   * Search prompts for the selection AI menu. Omitting it disables the menu
   * and its selection affordance entirely (e.g. for `private: true` notes).
   */
  onSelectionMenuSearch?: SelectionMenuSearchHandler
  /** Extra controls in the pending-replacement preview footer (e.g. Retry). */
  pendingReplacementActions?: ReactNode
  /** Called when a staged replacement is accepted or discarded. */
  onPendingReplacementResolve?: PendingReplacementResolveHandler
  /** Host rows for the `/` insert menu (note templates). */
  onSlashMenuSearch?: SlashMenuSearchHandler
  /** Handler when pressing ArrowUp/ArrowDown at the document edge. */
  onExitBoundary?: ExitBoundaryHandler | undefined
  /**
   * Ghost text over a leading empty H1 (the new-note flow's "Untitled");
   * omitted for documents without title semantics (the daily stream).
   */
  titlePlaceholder?: string
  /**
   * Extra classes for the editable root. The contenteditable is the editor's
   * root, so e.g. a `min-h-*` here makes the whole reserved area
   * click-to-focus (the daily stream uses this for per-day sizing).
   */
  className?: string
  /**
   * Text to find in this note. Every match is highlighted and the first one at
   * or after the caret is selected; an empty string (the default) clears the
   * highlights and leaves the caret alone.
   */
  searchQuery?: string
  /** Called when this note's match count or selected match changes. */
  onSearchChange?: (status: SearchStatus) => void
  /** Render selected fenced code blocks as host-owned widgets in document position. */
  renderCodeBlock?: CodeBlockRenderer
  /** Imperative handle (React 19 ref-as-prop). */
  handleRef?: Ref<NoteEditorHandle>
  /**
   * Extra nodes rendered inside meowdown's ProseKit context (rich modes) — e.g.
   * a feature keymap via `useKeymap`. They mount alongside the always-on
   * bullet-after-heading keymap.
   */
  children?: ReactNode
}

export function NoteEditor({
  initialContent,
  onChange,
  onDocChanged,
  markMode = 'hide',
  spellCheck = true,
  smoothCaretAnimation = true,
  timeFormat = '12h',
  dateFormat = 'mdy',
  openLinksInApp = true,
  bulletAfterHeading = false,
  blockHandle = false,
  resolveImageUrl,
  embedsAllowed,
  resolveAssetOpenPath,
  openAsset,
  saveFile,
  onUrlPaste,
  resolveFileLink,
  resolveFileInfo,
  onWikiLinkClick,
  onNoteLinkClick,
  renderWikilinkHoverCard,
  onWikiLinkPeek,
  onTagClick,
  onWikilinkSearch,
  onTagSearch,
  onSelectionMenuSearch,
  pendingReplacementActions,
  onPendingReplacementResolve,
  onSlashMenuSearch,
  onExitBoundary,
  children,
  titlePlaceholder,
  className,
  searchQuery,
  onSearchChange,
  renderCodeBlock,
  handleRef,
}: NoteEditorProps): ReactElement {
  const innerRef = useRef<EditorHandle>(null)
  const followDeepLink = useFollowDeepLink()
  useEffect(() => {
    markLaunch('editor')
  }, [])
  // Layout effect: queue the boot splash's fade in the frame this editor
  // first paints (src/lib/boot-splash.ts). A no-op after launch.
  useLayoutEffect(() => {
    releaseBootSplash('content')
  }, [])

  // The handlers below keep a stable identity for meowdown's lifetime — a new
  // identity rebuilds its extensions, which an uncontrolled editor cannot
  // absorb — so they read the current props from one latch instead of closing
  // over them. `useEffectEvent` is React's answer to that shape, but an effect
  // event may not be handed to another component and every one of these is a
  // `<MeowdownEditor>` prop, so the latch stays explicit.
  //
  // It refreshes in an insertion effect rather than a layout effect because
  // layout effects commit child-first: meowdown installs its extensions in one,
  // and the reconfigured state can dispatch straight back into `onDocChange`.
  // A parent layout effect would still be holding the previous render's
  // callbacks at that point, so an edit could be saved through the handler of
  // the note that was just navigated away from.
  const latest = {
    onChange,
    onDocChanged,
    onWikiLinkClick,
    onNoteLinkClick,
    onTagClick,
    resolveImageUrl,
    resolveAssetOpenPath,
    openAsset,
    saveFile,
    resolveFileInfo,
    onExitBoundary,
    openLinksInApp,
  }
  const latestRef = useRef(latest)
  useInsertionEffect(() => {
    latestRef.current = latest
  })

  const {
    item: lightboxImage,
    open: openLightbox,
    close: closeLightbox,
  } = useLightboxTransition<HTMLImageElement, LightboxImage>()

  useImperativeHandle(
    handleRef,
    (): NoteEditorHandle => ({
      getMarkdown: () => innerRef.current?.getMarkdown() ?? '',
      setMarkdown: (markdown) => {
        const inner = innerRef.current
        const view = inner?.editor?.view
        if (view === undefined) {
          inner?.setMarkdown(markdown)
          return
        }
        replaceKeepingSelection(view, () => inner?.setMarkdown(markdown))
      },
      // meowdown ≥0.33 collapses an active selection itself, so an insert
      // can never delete selected text — plain delegation is the whole story.
      insertMarkdown: (markdown, options) => innerRef.current?.insertMarkdown(markdown, options),
      focus: () => innerRef.current?.focus(),
      getSelection: () => innerRef.current?.getSelection() ?? { type: 'text', anchor: 0, head: 0 },
      setSelection: (selection) => innerRef.current?.setSelection(selection),
      placeArrivalCaret: (caret) => {
        const view = innerRef.current?.editor?.view
        if (view !== undefined) {
          placeArrivalCaret(view, caret)
        }
      },
      setSelectionAtPoint: (x, y) => {
        const found = innerRef.current?.editor?.view.posAtCoords({ left: x, top: y }) ?? null
        if (found === null) {
          return false
        }
        innerRef.current?.setSelection({ type: 'text', anchor: found.pos, head: found.pos })
        return true
      },
      getSelectedText: () => innerRef.current?.getSelectedText() ?? '',
      openSelectionMenu: () => innerRef.current?.openSelectionMenu(),
      startPendingReplacement: (options) =>
        innerRef.current?.startPendingReplacement(options) ?? false,
      appendPendingReplacementText: (text) => innerRef.current?.appendPendingReplacementText(text),
      acceptPendingReplacement: (options) => innerRef.current?.acceptPendingReplacement(options),
      discardPendingReplacement: () => innerRef.current?.discardPendingReplacement(),
      findNext: () => innerRef.current?.findNext(),
      findPrevious: () => innerRef.current?.findPrevious(),
      undo: () => innerRef.current?.editor?.commands.undo(),
      redo: () => innerRef.current?.editor?.commands.redo(),
      togglePage: () => {
        const editor = innerRef.current?.editor
        return editor === undefined || editor === null ? null : togglePageAtCaret(editor)
      },
      revealHeading: (fragment, options) => revealHeading(innerRef.current, fragment, options),
    }),
    [],
  )

  const readMarkdown = useCallback(() => innerRef.current?.getMarkdown() ?? null, [])
  const handleDocChange = useCallback(() => {
    const { onChange, onDocChanged } = latestRef.current
    if (onDocChanged !== undefined) {
      onDocChanged(readMarkdown)
    } else {
      onChange?.(innerRef.current?.getMarkdown() ?? '')
    }
  }, [readMarkdown])

  const handleExitBoundary: ExitBoundaryHandler = useCallback(
    (options) => latestRef.current.onExitBoundary?.(options) ?? false,
    [],
  )

  const handleWikilinkClick = useCallback(
    (payload: { target: string; event: MouseEvent | KeyboardEvent; mod: boolean }) =>
      latestRef.current.onWikiLinkClick?.({ target: payload.target, openInSplit: payload.mod }),
    [],
  )
  const handleTagClick = useCallback(
    (payload: TagClickPayload) =>
      latestRef.current.onTagClick?.(
        payload.tag,
        payload.event,
        tagLineIndex(innerRef.current, payload.event),
      ),
    [],
  )
  const postEmbeds = usePostEmbedResolvers(embedsAllowed)
  const handleResolveImageUrl = useCallback(
    (src: string) => inlineImageUrl(latestRef.current.resolveImageUrl?.(src)) ?? undefined,
    [],
  )
  const handleFilePaste = useCallback(
    async (file: File) => (await latestRef.current.saveFile?.(file)) ?? undefined,
    [],
  )
  const handleLinkClick = useCallback(
    // The event may also be the Mod-Enter key press that followed the link
    // (meowdown ≥0.33).
    ({ href, event, mod }: { href: string; event: MouseEvent | KeyboardEvent; mod: boolean }) => {
      // A graph-relative `assets/…` href (an attachment link) opens through
      // the generation-pinned asset command, never the URL opener — which
      // would receive a meaningless relative string.
      const assetPath = latestRef.current.resolveAssetOpenPath?.(href) ?? null
      if (assetPath !== null) {
        void Promise.resolve(latestRef.current.openAsset?.(assetPath)).catch((cause) => {
          console.error('open asset failed:', errorMessage(cause))
        })
        return
      }
      // A `kore://` link routes through the in-app deep-link pipeline:
      // the OS opener would deny the scheme (and a round-trip could land on
      // another installed flavor). It always dispatches in place, modifier or
      // not, because a deep link can be a write (a capture link) rather than
      // a place to open beside this one.
      if (isDeepLinkUrl(href)) {
        followDeepLink({ href })
        return
      }
      if (!isOpenableExternalUrl(href)) {
        // A scheme-less local href is a note link; the host resolves it
        // against this note's own directory.
        latestRef.current.onNoteLinkClick?.({ href, openInSplit: mod })
        return
      }
      // A moment of a video in this note plays it there, from that second.
      if (playMomentInNote(event.target, href)) {
        return
      }
      // Web links follow the app's one routing rule (the in-app browser,
      // Alt inverts) — the same behavior as the static surfaces.
      const altKey = 'altKey' in event && event.altKey
      openExternalUrl(href, {
        osBrowser: preferOsBrowser(altKey, latestRef.current.openLinksInApp),
      })
    },
    [followDeepLink],
  )
  // A file pill is a claimed link, so a click on it routes exactly like a
  // link click: `assets/…` through the asset opener, anything else through
  // the deep-link/URL path.
  const handleFileClick: FileClickHandler = useCallback(
    ({ href, event, mod }) => handleLinkClick({ href, event, mod }),
    [handleLinkClick],
  )
  const handleResolveFileInfo: FileInfoResolver = useCallback(
    (href) => latestRef.current.resolveFileInfo?.(href),
    [],
  )
  const handleImageClick = useCallback(
    // Touch surfaces deliver the tap's `touchend` instead of a click —
    // meowdown cancels it so iOS WebKit can't focus the editor (and raise
    // the keyboard) under the opening lightbox.
    ({
      src,
      alt,
      event,
    }: {
      src: string
      alt: string
      event: MouseEvent | TouchEvent | KeyboardEvent
    }) => {
      // While blocks are selected a touch on a picture belongs to its block
      // (held to select and drag it, tapped to drop it from the selection).
      if (event.target instanceof Element && event.target.closest('[data-block-selecting]')) {
        return
      }
      const displayUrl = latestRef.current.resolveImageUrl?.(src) ?? null
      if (displayUrl === null) {
        return
      }
      // The clicked target is the `<img>` or its meowdown image wrapper;
      // the source element drives the View Transition zoom.
      const sourceImage =
        event.target instanceof HTMLElement
          ? (event.target
              .closest('.md-image-view-preview, .md-image-preview')
              ?.querySelector('img') ?? null)
          : null
      openLightbox(sourceImage, {
        src: displayUrl,
        alt,
        openPath: latestRef.current.resolveAssetOpenPath?.(src) ?? null,
        openImage: latestRef.current.openAsset ?? null,
        transitionName: IMAGE_LIGHTBOX_TRANSITION_NAME,
      })
    },
    [openLightbox],
  )
  const handleOpenLightboxImage = useCallback((image: LightboxImage) => {
    if (image.openPath !== null && image.openImage !== null) {
      void Promise.resolve(image.openImage(image.openPath)).catch((cause) => {
        console.error('open image failed:', errorMessage(cause))
      })
    }
  }, [])

  return (
    <>
      <div
        className="contents"
        onPasteCapture={(event) => {
          if (event.clipboardData.files.length > 0) return
          const target = event.target
          if (!(target instanceof HTMLElement) || !target.closest('[contenteditable="true"]'))
            return
          const url = resourceUrl(event.clipboardData.getData('text/plain'))
          if (url !== null) onUrlPaste?.(url)
        }}
      >
        <MeowdownEditor
          handleRef={innerRef}
          mode={markMode}
          initialMarkdown={initialContent}
          // On the touch surface spellcheck is pinned off regardless of the
          // setting: iOS derives the keyboard's smart-quotes/smart-dashes traits
          // from it at focus time, and smart punctuation corrupts markdown
          // syntax ([[ wiki links, code spans, --- fences) — Plan 19 gate.
          // Autocorrect is independent and stays on (EditorInputTraits).
          spellCheck={isTouchEditorSurface() ? false : spellCheck}
          searchQuery={searchQuery ?? ''}
          {...(onSearchChange !== undefined ? { onSearchChange } : {})}
          // Kore's implementation-neutral `12h`/`24h` maps to meowdown's
          // `12`/`24` here at the boundary, like `markModeFromSyntax`.
          timeFormat={timeFormat === '24h' ? '24' : '12'}
          caretGlide={smoothCaretAnimation}
          bulletAfterHeading={bulletAfterHeading}
          // A pasted address takes its look from Settings, Links
          // (`link-paste-looks`), never Meowdown's always-embed.
          embedPaste={false}
          // Pinned off on the touch surface regardless of the caller: the grip is
          // revealed on hover and drag-reorders blocks with a pointer, neither of
          // which a touch webview can express. Turning it off also drops the drop
          // indicator, which meowdown gates on the same prop.
          blockHandle={isTouchEditorSurface() ? false : blockHandle}
          editorClassName={cn('kore-editor', className)}
          {...(titlePlaceholder !== undefined ? { placeholder: titlePlaceholder } : {})}
          onDocChange={handleDocChange}
          {...(renderCodeBlock !== undefined ? { renderCodeBlock } : {})}
          onWikilinkClick={handleWikilinkClick}
          onTagClick={handleTagClick}
          onLinkClick={handleLinkClick}
          onImageClick={handleImageClick}
          {...(onWikilinkSearch !== undefined ? { onWikilinkSearch } : {})}
          {...(onTagSearch !== undefined ? { onTagSearch } : {})}
          {...(onSelectionMenuSearch !== undefined ? { onSelectionMenuSearch } : {})}
          // Where the Link picker runs on Mac, its selection bubble carries
          // the AI button next to Link; elsewhere meowdown's own stays.
          selectionMenuAffordance={isTouchEditorSurface() || onWikilinkSearch === undefined}
          {...(pendingReplacementActions !== undefined ? { pendingReplacementActions } : {})}
          {...(onPendingReplacementResolve !== undefined ? { onPendingReplacementResolve } : {})}
          {...(onSlashMenuSearch !== undefined ? { onSlashMenuSearch } : {})}
          resolveImageUrl={handleResolveImageUrl}
          resolveXPost={postEmbeds.resolveXPost}
          resolveYouTubeVideo={postEmbeds.resolveYouTubeVideo}
          resolveWikiEmbed={resolveWikiEmbed}
          resolveWikilink={resolveWikilink}
          onFilePaste={handleFilePaste}
          {...(resolveFileLink !== undefined ? { resolveFileLink } : {})}
          resolveFileInfo={handleResolveFileInfo}
          onFileClick={handleFileClick}
          onExitBoundary={handleExitBoundary}
        >
          <EditorInputTraits />
          <DateChips dateFormat={dateFormat} />
          <FocusedEditorTracker />
          {isTouchEditorSurface() ? null : <RestingPointerGuard />}
          <SelectionShape />
          {/* Only a pane that persists files gets the toolbar's attach button;
            `handleFilePaste` is the same handler meowdown pastes through. */}
          <FormattingToolbarBridge
            {...(saveFile !== undefined ? { saveFile: handleFilePaste } : {})}
          />
          {/* An editor that links notes can also link selected text. */}
          {onWikilinkSearch !== undefined ? (
            <LinkPicker
              dateFormat={dateFormat}
              aiEnabled={onSelectionMenuSearch !== undefined}
              onOpenAi={() => innerRef.current?.openSelectionMenu()}
              onPeekLink={onWikiLinkPeek}
            />
          ) : null}
          {blockHandle && !isTouchEditorSurface() ? (
            <BlockActionToolbar
              aiEnabled={onSelectionMenuSearch !== undefined}
              onOpenAi={() => innerRef.current?.openSelectionMenu()}
            />
          ) : null}
          {renderWikilinkHoverCard !== undefined ? (
            <WikilinkHoverCard className="kore-hover-card">
              {renderWikilinkHoverCard}
            </WikilinkHoverCard>
          ) : null}
          {children}
        </MeowdownEditor>
      </div>
      <ImageLightbox
        image={lightboxImage}
        onClose={closeLightbox}
        onOpenImage={handleOpenLightboxImage}
      />
    </>
  )
}

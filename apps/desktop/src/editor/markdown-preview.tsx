import { useCallback, useEffect, useMemo, useRef, type ReactElement } from 'react'
import { NO_POST_EMBEDS, type PostEmbedResolvers } from '@/editor/use-post-embed-resolvers'
import { MarkdownView } from '@meowdown/react'
import {
  separateCalloutTitles,
  withoutBlockIds,
  withUndrawnDiagramsAsCode,
  type DateFormat,
} from '@kore/core'
import { PaneErrorBoundary } from '@/components/pane-error-boundary'
import { toggleCalloutFromClick } from '@/editor/callout-dom'
import { useCalloutDom } from '@/editor/use-callout-dom'
import { useDateChipDom } from '@/editor/use-date-chip-dom'
import { useMentionDom } from '@/editor/use-mention-dom'
import { isOpenableExternalUrl, useOpenExternalLink } from '@/editor/open-external-link'
import { isDeepLinkUrl } from '@/lib/deep-links/parse'
import { cn } from '@/lib/utils'
import { resolveWikiEmbed } from '@/editor/resolve-wiki-embed'
import { resolveWikilink } from '@/editor/resolve-wikilink'

/**
 * A read-only rendering of note markdown via @meowdown/react's `<MarkdownView>`
 * in `hide` mark mode, so previews look exactly like the note would in the
 * editor (wiki-link chips, images, and headings included) but without mounting a
 * ProseMirror editor. The view is never editable, so this can render any note
 * (protected ones included) without ever writing.
 *
 * `content` is live: changing it re-renders the preview, so one mounted preview
 * can follow a moving selection (the palette's preview pane).
 *
 * Obsidian callouts get their title, icon and color here too
 * (`callout-dom.ts`); an interactive preview folds `[!x]-`/`[!x]+` callouts
 * on a title click, in the view only, and a passive one shows them open.
 */

interface MarkdownPreviewProps {
  /** The markdown body to render (callers strip frontmatter first). */
  content: string
  /** Resolve `![…](…)` sources to displayable URLs; unresolved images are skipped. */
  resolveImageUrl?: (src: string) => string | null
  /**
   * Navigate a clicked `[[wiki link]]` target. Omitted, links render as
   * inert chips (the palette preview's behavior). `openInSplit` carries the
   * ⌘/Ctrl the click held, so the host can open the target in the pane
   * beside this one.
   */
  onWikiLinkClick?: (options: { target: string; openInSplit: boolean }) => void
  /**
   * A Markdown link with no web address (`[Plan](Active/Plan.md)`, a path on
   * disk): a note link the host resolves. Omitted, such a link does nothing.
   */
  onNoteLinkClick?: (options: { href: string; openInSplit: boolean }) => void
  /**
   * Whether rendered links, images, and task checkboxes can be activated
   * (default true). A passive preview renders no anchors, focusable controls,
   * or remote embeds.
   */
  interactive?: boolean
  /**
   * Draw `[[2026-11-16]]` links as the editor's date chips in this format.
   * Omitted, they show the daily-note key.
   */
  dateFormat?: DateFormat
  /**
   * Draw X post and YouTube images as the editor's post cards, fetching
   * through these resolvers (the host gates them on the note's privacy).
   * Omitted, they draw nothing. A passive preview that draws them stays
   * passive: its links and checkboxes swallow clicks.
   */
  postEmbeds?: PostEmbedResolvers
  /** Extra classes for the rendered root. */
  className?: string
}

export function MarkdownPreview({
  content,
  resolveImageUrl,
  onWikiLinkClick,
  onNoteLinkClick,
  interactive = true,
  dateFormat,
  postEmbeds,
  className,
}: MarkdownPreviewProps): ReactElement {
  const openExternalLink = useOpenExternalLink()
  // The resolver and click handler are read through refs so a changing prop
  // never gives MarkdownView a new callback identity (which would re-render its
  // whole tree).
  const resolveRef = useRef(resolveImageUrl)
  const navigateRef = useRef(onWikiLinkClick)
  const noteLinkRef = useRef(onNoteLinkClick)
  useEffect(() => {
    resolveRef.current = resolveImageUrl
    navigateRef.current = onWikiLinkClick
    noteLinkRef.current = onNoteLinkClick
  })

  // Hosts either always pass the handler (chat) or never do (palette
  // preview), and a passive preview forces links inert either way. An inert
  // preview omits the handler so a chip click is a no-op rather than a dead
  // navigation.
  const navigates = interactive && onWikiLinkClick != null
  // Meowdown draws post cards only in an interactive view, which also turns
  // links into anchors and checkboxes live; a passive host that wants the
  // cards keeps those inert by swallowing clicks below.
  const drawsActiveView = interactive || postEmbeds !== undefined
  const embeds = postEmbeds ?? NO_POST_EMBEDS

  const resolveImageUrlStable = useCallback(
    (src: string) => resolveRef.current?.(src) ?? undefined,
    [],
  )
  const onWikilinkClickStable = useCallback(
    (payload: { target: string; event: MouseEvent | KeyboardEvent; mod: boolean }) =>
      navigateRef.current?.({
        target: payload.target,
        openInSplit: payload.mod,
      }),
    [],
  )

  const onLinkClickStable = useCallback<typeof openExternalLink>(
    (payload) => {
      const noteLink = noteLinkRef.current
      if (
        noteLink !== undefined &&
        !isDeepLinkUrl(payload.href) &&
        !isOpenableExternalUrl(payload.href)
      ) {
        payload.event.preventDefault()
        noteLink({ href: payload.href, openInSplit: payload.mod })
        return
      }
      openExternalLink(payload)
    },
    [openExternalLink],
  )

  // `^id` markers are Obsidian anchors, never text a reader sees (Plan 33 C3).
  const markdown = useMemo(
    () => withUndrawnDiagramsAsCode(separateCalloutTitles(withoutBlockIds(content))),
    [content],
  )
  const hostRef = useRef<HTMLDivElement>(null)
  // Dates first: a callout stamps its title by the text it reads, so the
  // date chips must already be in that text or the stamp goes stale.
  useDateChipDom(hostRef, dateFormat)
  // Favicons are a request to each linked site: only where the host lets
  // embeds fetch (its privacy gate).
  useMentionDom(hostRef, postEmbeds !== undefined)
  // A passive preview can't be clicked open, so it shows folded callouts open.
  useCalloutDom(hostRef, interactive)

  // Previews float outside the panes (palette, hover cards, chat), so a note
  // that cannot render gets its own boundary here rather than blanking the app.
  return (
    <PaneErrorBoundary
      resetKey={content}
      surface="preview"
      path={null}
      fallback={<p className="text-xs text-text-muted">This preview couldn’t be shown.</p>}
    >
      <div
        ref={hostRef}
        className="contents"
        {...(interactive
          ? {
              onClick: (event) => {
                if (toggleCalloutFromClick(event.target)) {
                  event.preventDefault()
                  event.stopPropagation()
                }
              },
            }
          : drawsActiveView
            ? {
                onClickCapture: (event) => {
                  event.preventDefault()
                },
              }
            : {})}
      >
        <MarkdownView
          markdown={markdown}
          markMode="hide"
          interactive={drawsActiveView}
          resolveImageUrl={resolveImageUrlStable}
          // Embed data is fetched only through a host's resolvers: a preview
          // can show a private note.
          resolveXPost={embeds.resolveXPost}
          resolveYouTubeVideo={embeds.resolveYouTubeVideo}
          resolveWikiEmbed={resolveWikiEmbed}
          resolveWikilink={resolveWikilink}
          {...(interactive ? { onLinkClick: onLinkClickStable } : {})}
          {...(navigates ? { onWikilinkClick: onWikilinkClickStable } : {})}
          className={cn('kore-editor', className)}
        />
      </div>
    </PaneErrorBoundary>
  )
}

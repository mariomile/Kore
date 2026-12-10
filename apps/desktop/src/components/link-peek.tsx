import { lazy, Suspense, useEffect, useMemo, useRef, useState, type ReactElement } from 'react'
import {
  noteFolderCrumbs,
  resolveExistingWikiTarget,
  splitFrontmatter,
  wikilinkTarget,
} from '@kore/core'
import { ExternalLink, PanelRight } from '@/components/icons'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { Button } from '@/components/ui/button'
import { Popover, PopoverContent } from '@/components/ui/popover'
import { WikiLinkHoverPreview } from '@/components/wiki-link-hover-preview'
import { flushOpenDocuments, openSession } from '@/editor/open-documents'
import { passivePreviewImageResolver } from '@/editor/preview-image-url'
import { useAssetPersistence } from '@/editor/use-asset-persistence'
import { readExistingNoteSource } from '@/lib/read-existing-note-source'
import { useGraph } from '@/providers/graph-provider'
import { useOptionalPanes, useScopedPaneId } from '@/providers/panes-provider'
import { useSettings } from '@/providers/settings-provider'
import { routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'

// The peek holds a whole note pane, which holds this peek: loaded on first
// use, which also keeps the cycle out of module evaluation.
const NotePane = lazy(() =>
  import('@/components/note-pane').then((module) => ({ default: module.NotePane })),
)

/** ⌘↩ docks the peek as a pane beside this one. */
const SPLIT_BINDING = 'Mod-Enter'

export interface LinkPeekRequest {
  /** The `[[link]]`'s target as written. */
  readonly target: string
  /** The link's label on screen, which the peek opens from. */
  readonly anchor: HTMLElement
}

type Resolved =
  | { readonly kind: 'pending' }
  | { readonly kind: 'editable'; readonly path: string }
  | { readonly kind: 'readOnly'; readonly path: string; readonly markdown: string }

/**
 * A force-clicked (or ⌥-clicked) `[[link]]` opens its note in place: a card
 * over the page holding the note itself, editable, so a fact gets fixed
 * without leaving. Split (⌘↩) docks it as a pane beside this one; Open goes
 * there. A note already open somewhere peeks read-only, since one note never
 * runs two editors. A link to no note peeks nothing.
 */
export function LinkPeek({
  request,
  onClose,
}: {
  request: LinkPeekRequest
  onClose: () => void
}): ReactElement | null {
  const resolved = useResolvedPeek(request.target, onClose)
  const anchor = useStableAnchor(request.anchor)
  const { navigate } = useRouter()
  const panes = useOptionalPanes()
  const paneId = useScopedPaneId()
  if (resolved.kind === 'pending') {
    return null
  }
  const { path } = resolved
  // Whatever the peek typed is on disk before the note opens elsewhere.
  const leave = (go: () => void): void => {
    void flushOpenDocuments().finally(() => {
      onClose()
      go()
    })
  }
  const split =
    panes === null || paneId === null
      ? null
      : () => leave(() => panes.openInPane(routeForPath(path), { from: paneId }))
  const crumbs = noteFolderCrumbs(path)

  return (
    <Popover
      open
      onOpenChange={(open) => {
        if (!open) {
          onClose()
        }
      }}
    >
      <PopoverContent
        anchor={anchor}
        side="bottom"
        align="start"
        sideOffset={8}
        data-testid="link-peek"
        className="w-[min(36rem,calc(100vw-2rem))] gap-0 overflow-hidden p-0"
        onKeyDown={(event) => {
          if (split !== null && event.key === 'Enter' && (event.metaKey || event.ctrlKey)) {
            event.preventDefault()
            split()
          }
        }}
      >
        <div className="flex items-center gap-1 py-1.5 pr-1.5 pl-4">
          <span className="min-w-0 flex-1 truncate text-xs text-text-muted">
            {crumbs.length > 0 ? crumbs.map((crumb) => crumb.name).join(' › ') : 'Peek'}
          </span>
          {split !== null ? (
            <Button type="button" variant="ghost" size="sm" onClick={split}>
              <PanelRight aria-hidden className="size-4" />
              Split
              <ShortcutKeys binding={SPLIT_BINDING} ghost />
            </Button>
          ) : null}
          <Button
            type="button"
            variant="ghost"
            size="sm"
            onClick={() => leave(() => navigate(routeForPath(path)))}
          >
            <ExternalLink aria-hidden className="size-4" />
            Open
          </Button>
        </div>
        <div className="max-h-[min(32rem,70vh)] overflow-y-auto overscroll-contain">
          {resolved.kind === 'editable' ? (
            <Suspense fallback={null}>
              <NotePane
                path={path}
                autoFocus
                showBacklinks={false}
                showBreadcrumb={false}
                className="px-4 pb-6"
              />
            </Suspense>
          ) : (
            <ReadOnlyBody path={path} markdown={resolved.markdown} />
          )}
        </div>
      </PopoverContent>
    </Popover>
  )
}

function ReadOnlyBody({ path, markdown }: { path: string; markdown: string }): ReactElement {
  const { settings } = useSettings()
  const { graph } = useGraph()
  const { resolveImageUrl, resolveAssetOpenPath } = useAssetPersistence(graph?.generation ?? null)
  const previewImageUrl = useMemo(
    () => passivePreviewImageResolver({ resolveImageUrl, resolveAssetOpenPath }),
    [resolveAssetOpenPath, resolveImageUrl],
  )
  return (
    <div className="px-4 pb-4">
      <WikiLinkHoverPreview
        path={path}
        markdown={markdown}
        dateFormat={settings.dateFormat}
        resolveImageUrl={previewImageUrl}
      />
    </div>
  )
}

/**
 * The link's box to open from. The editor can redraw the link's label right
 * after the click that peeked it, leaving the element detached (it would
 * measure at the window's corner): then the box it had is used.
 */
function useStableAnchor(element: HTMLElement): { getBoundingClientRect: () => DOMRect } {
  return useMemo(() => {
    const opened = element.getBoundingClientRect()
    return {
      getBoundingClientRect: () => (element.isConnected ? element.getBoundingClientRect() : opened),
    }
  }, [element])
}

/** Where the link goes, and whether the peek may edit it; closes on no note. */
function useResolvedPeek(target: string, onClose: () => void): Resolved {
  const { graph } = useGraph()
  const generation = graph?.generation ?? null
  const [resolved, setResolved] = useState<Resolved>({ kind: 'pending' })
  const close = useRef(onClose)
  close.current = onClose
  useEffect(() => {
    if (generation === null) {
      close.current()
      return
    }
    let live = true
    void (async () => {
      const resolution = await resolveExistingWikiTarget(wikilinkTarget(target), generation)
      if (resolution.kind !== 'resolved') {
        throw new Error(`no note for ${target}`)
      }
      const { path } = resolution
      const next: Resolved =
        openSession(path) === null
          ? { kind: 'editable', path }
          : {
              kind: 'readOnly',
              path,
              markdown: splitFrontmatter(await readExistingNoteSource(path, generation)).body,
            }
      if (live) {
        setResolved(next)
      }
    })().catch(() => {
      if (live) {
        close.current()
      }
    })
    return () => {
      live = false
    }
  }, [target, generation])
  return resolved
}

import { useEffect, useRef, useState, type ReactElement, type RefObject } from 'react'
import { useQuery } from '@tanstack/react-query'
import { assetUrl, pdfDisplayName, pdfPages, type PdfPageSize } from '@kore/core'
import { PageHeader } from '@/components/ui/page-header'
import { useAssetPersistence } from '@/editor/use-asset-persistence'
import { isMobileSurface } from '@/lib/platform-surface'
import { MobileScreenHeader } from '@/mobile/screen-header'
import { useBarHeightVar } from '@/mobile/use-bar-height'
import { useGraph } from '@/providers/graph-provider'
import { useRouter } from '@/routing/router'
import { OpenExternallyButton, ShareFileButton } from './file-screen-actions'

interface PdfFile {
  path: string
  generation: number | null
  /** The PDF's asset URL, null without an open vault. */
  url: string | null
  title: string
  fileName: string
}

/**
 * A PDF from the vault as a page of its own, the way an HTML page reads: a
 * tab on the Mac, a pushed screen on iPhone. The Mac shows it in the
 * webview's own PDF viewer (zoom, search, selection). The iPhone webview
 * draws only a framed PDF's first page, so there every page is a picture
 * Core Graphics draws (`kore-pdf-page=N`, cached, fetched as it nears the
 * viewport), and a tap opens Apple's viewer to zoom and search.
 */
export function PdfFileScreen({ path }: { path: string }): ReactElement {
  const { graph } = useGraph()
  const generation = graph?.generation ?? null
  const file: PdfFile = {
    path,
    generation,
    url: generation === null ? null : assetUrl(generation, path),
    title: pdfDisplayName(path),
    fileName: path.split('/').at(-1) ?? path,
  }
  return isMobileSurface() ? (
    <MobilePdfFileScreen file={file} />
  ) : (
    <DesktopPdfFileScreen file={file} />
  )
}

function DesktopPdfFileScreen({ file }: { file: PdfFile }): ReactElement {
  return (
    <div className="flex h-full min-h-0 flex-col">
      <PageHeader title={file.title} description={file.path}>
        <OpenExternallyButton
          path={file.path}
          generation={file.generation}
          label="Open in Preview"
        />
      </PageHeader>
      <div className="flex min-h-0 flex-1 flex-col pr-7 pb-6 pl-12">
        {file.url === null ? (
          <Unavailable />
        ) : (
          <iframe
            title={file.title}
            src={file.url}
            // Unsandboxed on purpose: the webview's PDF viewer does not run
            // in a sandboxed frame (the protocol serves PDFs without one).
            className="min-h-0 w-full flex-1 rounded-xl border border-border bg-surface shadow-sm"
          />
        )}
      </div>
    </div>
  )
}

function MobilePdfFileScreen({ file }: { file: PdfFile }): ReactElement {
  const { navigate, back, canBack } = useRouter()
  const { scopeRef, barRef } = useBarHeightVar('--mobile-header-height')
  const { openAsset } = useAssetPersistence(file.generation)
  const { data: pages } = useQuery({
    queryKey: ['pdf-pages', file.generation, file.path],
    queryFn: () => pdfPages(file.path, file.generation ?? 0),
    enabled: file.generation !== null,
  })
  const openWhole = (): void => {
    void openAsset(file.path)
  }
  return (
    <div ref={scopeRef} className="relative flex h-full w-screen flex-col">
      <MobileScreenHeader
        ref={barRef}
        title={file.title}
        onBack={() => (canBack ? back() : navigate({ kind: 'allNotes', filter: { kind: 'all' } }))}
        trailing={
          <ShareFileButton url={file.url} fileName={file.fileName} type="application/pdf" />
        }
      />
      <main
        className="relative min-h-0 flex-1 overflow-y-auto bg-surface-sunken"
        style={{ paddingTop: 'var(--mobile-header-height, 0px)' }}
      >
        {file.url === null || pages?.length === 0 ? (
          <Unavailable onOpen={openWhole} />
        ) : pages === undefined ? null : (
          <PageStack url={file.url} pages={pages} title={file.title} onOpen={openWhole} />
        )}
      </main>
    </div>
  )
}

/** Every page as a white sheet, its shape known before its picture lands. */
function PageStack({
  url,
  pages,
  title,
  onOpen,
}: {
  url: string
  pages: readonly PdfPageSize[]
  title: string
  onOpen: () => void
}): ReactElement {
  const list = useRef<HTMLOListElement>(null)
  const current = useCurrentPage(list, pages.length)
  return (
    <>
      <ol
        ref={list}
        className="flex flex-col items-center gap-4 px-4 pt-3 pb-[calc(var(--mobile-tab-bar-height,0px)+4rem)]"
      >
        {pages.map((page, index) => (
          <li key={index} data-page={index + 1} className="w-full">
            <button
              type="button"
              onClick={onOpen}
              aria-label={`${title}, page ${index + 1} of ${pages.length}. Open to zoom`}
              className="block w-full overflow-hidden rounded-md bg-white shadow-sm"
              style={{ aspectRatio: `${page.width} / ${page.height}` }}
            >
              <img
                src={`${url}?kore-pdf-page=${index + 1}`}
                alt=""
                loading="lazy"
                decoding="async"
                draggable={false}
                className="size-full"
              />
            </button>
          </li>
        ))}
      </ol>
      {pages.length > 1 ? (
        <div className="pointer-events-none sticky bottom-[calc(var(--mobile-tab-bar-height,env(safe-area-inset-bottom))+0.75rem)] flex justify-center">
          <span className="rounded-full bg-surface px-3 py-1 text-[13px] font-medium text-text-secondary tabular-nums shadow-md">
            {current} / {pages.length}
          </span>
        </div>
      ) : null}
    </>
  )
}

/** The page most in view, from 1, as the stack scrolls. */
function useCurrentPage(list: RefObject<HTMLOListElement | null>, count: number): number {
  const [current, setCurrent] = useState(1)
  useEffect(() => {
    const visible = new Map<number, number>()
    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          const page = Number((entry.target as HTMLElement).dataset.page)
          visible.set(page, entry.intersectionRatio)
        }
        let best = 1
        let ratio = -1
        for (const [page, seen] of visible) {
          if (seen > ratio) {
            best = page
            ratio = seen
          }
        }
        setCurrent(best)
      },
      { threshold: [0, 0.25, 0.5, 0.75, 1] },
    )
    for (const item of list.current?.children ?? []) {
      observer.observe(item)
    }
    return () => {
      observer.disconnect()
    }
  }, [list, count])
  return current
}

function Unavailable({ onOpen }: { onOpen?: () => void }): ReactElement {
  return (
    <div className="flex flex-1 flex-col items-center justify-center gap-3 p-8 text-center">
      <p className="text-sm text-text-muted">This PDF can’t be shown here.</p>
      {onOpen === undefined ? null : (
        <button
          type="button"
          onClick={onOpen}
          className="h-11 rounded-full bg-surface-hover px-5 text-sm font-medium text-text"
        >
          Open
        </button>
      )}
    </div>
  )
}

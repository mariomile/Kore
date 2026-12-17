import type { ReactElement } from 'react'
import { canvasDisplayName } from '@kore/core'
import { LayoutTemplate } from '@/components/icons'
import { PageLoading } from '@/components/page-loading'
import { EmptyState } from '@/components/ui/empty-state'
import { isMobileSurface } from '@/lib/platform-surface'
import { MobilePushedFileFrame } from '@/mobile/pushed-file-frame'
import { CanvasBoard } from './canvas-board'
import { CanvasIndex } from './canvas-index'
import { useCanvasDocument, useCanvasEditor } from './use-canvas'

interface CanvasScreenProps {
  /** The `.canvas` file, or null for the list of every canvas. */
  path: string | null
}

/**
 * A JSON Canvas board (Obsidian's `.canvas`): its cards, groups and arrows
 * on a board you pan and zoom. On the Mac its cards can be moved, resized,
 * added and removed; every write patches the file's own JSON, so it keeps
 * working in Obsidian. On the iPhone it is a view.
 */
export function CanvasScreen({ path }: CanvasScreenProps): ReactElement {
  // Keyed by path: the undo history belongs to one file.
  return path === null ? <CanvasIndex /> : <CanvasFileScreen key={path} path={path} />
}

function CanvasFileScreen({ path }: { path: string }): ReactElement {
  const state = useCanvasDocument(path)
  const editor = useCanvasEditor(path)
  const name = canvasDisplayName(path)
  // No page header: a board is all canvas. The Mac's tab names it; the
  // iPhone gets the stack's glass bar, with the board running under it.
  const body =
    state.status === 'loading' ? (
      <PageLoading label="Loading canvas" />
    ) : state.status === 'error' ? (
      <p role="alert" className="px-6 py-6 text-sm text-text-muted">
        Couldn’t open this canvas: {state.message}
      </p>
    ) : state.canvas.nodes.length === 0 && editor === null ? (
      <EmptyState icon={LayoutTemplate} title="This canvas is empty" />
    ) : (
      <CanvasBoard canvas={state.canvas} label={name} editor={editor} />
    )
  return isMobileSurface() ? (
    <MobilePushedFileFrame title={name} fallback={{ kind: 'canvas', path: null }}>
      {body}
    </MobilePushedFileFrame>
  ) : (
    <div className="flex h-full min-h-0 flex-col">{body}</div>
  )
}

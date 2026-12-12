import { useState, type ReactElement } from 'react'
import { canvasDisplayName, canvasFolder, type CanvasEntry } from '@kore/core'
import { GRID_CARD_BUTTON_CLASS, GRID_CARD_CLASS } from '@/components/all-notes/grid-card-classes'
import { ChevronDown, ChevronRight, Folder, LayoutTemplate, Plus } from '@/components/icons'
import { PageLoading } from '@/components/page-loading'
import { EmptyState } from '@/components/ui/empty-state'
import { PageHeader } from '@/components/ui/page-header'
import { formatRecencyLabel } from '@/lib/dates'
import { isMobileSurface } from '@/lib/platform-surface'
import { cn } from '@/lib/utils'
import { MobilePushedFileFrame } from '@/mobile/pushed-file-frame'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'
import { CanvasThumbnail } from './canvas-thumbnail'
import { NewCanvasDialog } from './new-canvas-dialog'
import { useCanvasDocument, useCanvasEntries } from './use-canvas'

/** Wider than a note card's column: a board needs room to read as one. */
const MAC_GRID_CLASS =
  'grid grid-cols-[repeat(auto-fill,minmax(17rem,1fr))] gap-4 pb-8 pl-12 pr-7 pt-2'
const PHONE_GRID_CLASS = 'grid grid-cols-2 gap-3 px-4 pb-3 pt-2'

/** The preview well: the board's ground, dotted like a canvas. */
const WELL_CLASS =
  'm-1.5 flex items-center justify-center overflow-hidden rounded-xl bg-surface-sunken bg-[radial-gradient(var(--border-strong)_1px,transparent_1px)] bg-size-[14px_14px]'

function folderName(path: string): string {
  const folder = canvasFolder(path)
  return folder === '' ? 'Vault' : (folder.split('/').at(-1) ?? folder)
}

/**
 * Every canvas in the vault as a card showing the board itself, newest
 * first, opening its canvas. On the Mac the first card makes a new one.
 * Boards under an `archive` folder wait in a collapsed Archived section.
 * The iPhone shows the same cards; there canvases are views, so it makes
 * none.
 */
export function CanvasIndex(): ReactElement {
  const phone = isMobileSurface()
  const { entries, failed } = useCanvasEntries()
  const [creating, setCreating] = useState(false)
  const [archiveOpen, setArchiveOpen] = useState(false)
  const current = entries?.filter((entry) => !entry.archived) ?? []
  const archived = entries?.filter((entry) => entry.archived) ?? []
  const gridClass = phone ? PHONE_GRID_CLASS : MAC_GRID_CLASS

  const body = failed ? (
    <p role="alert" className="px-12 text-sm text-text-muted">
      Couldn’t list the canvases.
    </p>
  ) : entries === undefined ? (
    <PageLoading label="Loading canvases" />
  ) : phone && entries.length === 0 ? (
    <EmptyState
      icon={LayoutTemplate}
      title="No canvases yet"
      description="Make one on your Mac, or ask an agent to draw one."
      className="my-auto"
    />
  ) : (
    <>
      <ul aria-label="Canvases" className={gridClass}>
        {phone ? null : (
          <li>
            <NewCanvasCard onPress={() => setCreating(true)} />
          </li>
        )}
        {current.map((entry) => (
          <li key={entry.path}>
            <CanvasCard entry={entry} compact={phone} />
          </li>
        ))}
      </ul>
      {archived.length === 0 ? null : (
        <section aria-label="Archived canvases" className="pb-6">
          <button
            type="button"
            aria-expanded={archiveOpen}
            onClick={() => setArchiveOpen((open) => !open)}
            className={cn(
              'flex items-center gap-1.5 rounded-full bg-surface-hover text-text-secondary transition-colors duration-150 ease-swift hover:bg-surface-active',
              phone
                ? 'mx-4 mt-2 h-11 px-4 text-[15px]'
                : 'mt-2 ml-12 h-8 pr-3.5 pl-2.5 text-[13px]',
            )}
          >
            {archiveOpen ? (
              <ChevronDown aria-hidden className="size-4" />
            ) : (
              <ChevronRight aria-hidden className="size-4" />
            )}
            Archived
            <span className="tabular-nums text-text-muted">{archived.length}</span>
          </button>
          {archiveOpen ? (
            <ul aria-label="Archived" className={cn(gridClass, 'mt-3')}>
              {archived.map((entry) => (
                <li key={entry.path}>
                  <CanvasCard entry={entry} compact={phone} muted />
                </li>
              ))}
            </ul>
          ) : null}
        </section>
      )}
    </>
  )

  if (phone) {
    return (
      <MobilePushedFileFrame title="Canvases" fallback={{ kind: 'notes' }}>
        <div className="flex min-h-0 flex-1 flex-col overflow-auto bg-surface-sunken pb-[calc(var(--mobile-tab-bar-height,0px)+1.5rem)]">
          {body}
        </div>
      </MobilePushedFileFrame>
    )
  }
  return (
    <div className="flex h-full min-h-0 flex-col overflow-auto bg-surface-sunken">
      <PageHeader
        title="Canvases"
        description={
          entries === undefined || current.length === 0
            ? undefined
            : `${current.length} ${current.length === 1 ? 'board' : 'boards'}`
        }
      />
      {body}
      {creating ? (
        <NewCanvasDialog
          suggestedFolder={current[0] === undefined ? '' : canvasFolder(current[0].path)}
          onClose={() => setCreating(false)}
        />
      ) : null}
    </div>
  )
}

function NewCanvasCard({ onPress }: { onPress: () => void }): ReactElement {
  return (
    <div className="group relative flex flex-col rounded-2xl">
      <button
        type="button"
        aria-label="New canvas"
        onClick={onPress}
        className={GRID_CARD_BUTTON_CLASS}
      />
      <div
        aria-hidden
        className="m-1.5 flex aspect-[16/10] items-center justify-center rounded-xl bg-surface-hover transition-colors duration-150 ease-swift group-hover:bg-surface-active"
      >
        <span className="flex size-11 items-center justify-center rounded-full bg-accent-fill text-text-on-brand shadow-sm transition-transform duration-150 ease-swift group-hover:scale-105">
          <Plus className="size-5" />
        </span>
      </div>
      <div aria-hidden className="px-3.5 pt-1 pb-3">
        <p className="truncate text-sm font-semibold text-text">New canvas</p>
        <p className="mt-0.5 text-xs text-text-secondary">Blank board</p>
      </div>
    </div>
  )
}

function CanvasCard({
  entry,
  compact,
  muted = false,
}: {
  entry: CanvasEntry
  /** The phone's half-width card: a square well, no date. */
  compact: boolean
  /** An archived board: its preview steps back. */
  muted?: boolean
}): ReactElement {
  const { navigate } = useRouter()
  const { settings } = useSettings()
  const state = useCanvasDocument(entry.path)
  const name = canvasDisplayName(entry.path)
  return (
    <div className={GRID_CARD_CLASS}>
      <button
        type="button"
        aria-label={name}
        title={entry.path}
        onClick={() => navigate({ kind: 'canvas', path: entry.path })}
        className={GRID_CARD_BUTTON_CLASS}
      />
      <div
        aria-hidden
        className={cn(
          WELL_CLASS,
          compact ? 'aspect-square p-2' : 'aspect-[16/10] p-3.5',
          muted && 'opacity-60',
        )}
      >
        {state.status === 'ready' ? (
          state.canvas.nodes.length === 0 ? (
            <span className="text-xs text-text-muted">Empty</span>
          ) : (
            <CanvasThumbnail canvas={state.canvas} />
          )
        ) : null}
      </div>
      <div aria-hidden className={cn('pt-1', compact ? 'px-3 pb-2.5' : 'px-3.5 pb-3')}>
        <p
          className={cn(
            'truncate text-sm font-semibold',
            muted ? 'text-text-secondary' : 'text-text',
          )}
        >
          {name}
        </p>
        <p className="mt-0.5 flex min-w-0 items-center gap-1 text-xs text-text-secondary">
          <Folder className="size-3 flex-none" />
          <span className="min-w-0 truncate">{folderName(entry.path)}</span>
          {compact || entry.modifiedMs <= 0 ? null : (
            <span className="ml-auto flex-none pl-2 tabular-nums text-text-muted">
              {formatRecencyLabel(entry.modifiedMs, settings)}
            </span>
          )}
        </p>
      </div>
    </div>
  )
}

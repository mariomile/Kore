import { useCallback, useState, type ReactElement, type ReactNode } from 'react'
import { useQuery } from '@tanstack/react-query'
import { wikiLinkTargetForTitle } from '@kore/core'
import { ExternalLink, FolderMove, Link, Pin, PinOff, Share, Trash } from '@/components/icons'
import { NoteCardPreview } from '@/components/all-notes/note-card-preview'
import { Dialog, DialogContent, DialogTitle } from '@/components/ui/dialog'
import { toast } from '@/components/ui/toast'
import { usePassiveImageResolver } from '@/hooks/use-note-card-images'
import { toggleNotePinned } from '@/lib/note-pin'
import { readExistingNoteSource } from '@/lib/read-existing-note-source'
import { cn } from '@/lib/utils'
import { MoveToDrawer } from '@/mobile/move-to-drawer'
import { NoteDeleteDialog } from '@/mobile/note-delete-dialog'
import { shareNote } from '@/mobile/share'
import { noteRowTitle, type NoteRowModel } from '@/mobile/swipeable-note-row'
import { TOUCH_MENU_ITEM } from '@/mobile/touch-menu'
import { useGraph } from '@/providers/graph-provider'
import './note-peek.css'

/** A held note and where it sat on screen, so the peek lifts from that spot. */
export interface NotePeekTarget {
  row: NoteRowModel
  /** The pressed row or card's top edge in viewport pixels. */
  anchorTop: number
}

interface NotePeekProps {
  target: NotePeekTarget
  onOpen: (path: string) => void
  /** Called once the peek and any sheet it led to are gone. */
  onDismissed: () => void
  /** Called after Delete moved the note to the trash. */
  onDeleted?: ((path: string) => void) | undefined
}

/** What the peek shows: the lifted note, or the sheet one of its actions opened. */
type PeekPhase = 'peek' | 'closing' | 'move' | 'delete'

/**
 * Kore Native's long-press on a note, in the webview: the page behind blurs,
 * the note lifts out of its row or card as a page of its own (its real
 * rendered preview, not the one-line snippet), and the quick actions sit
 * under it: Open, Pin, Move, Copy Link, Share, Delete. A tap on the page
 * opens the note; a tap anywhere else lets it go. Move and Delete hand over
 * to the same sheets the row's swipe actions use.
 */
export function NotePeek({ target, onOpen, onDismissed, onDeleted }: NotePeekProps): ReactElement {
  const { row } = target
  const { graph } = useGraph()
  const generation = graph?.generation ?? null
  const title = noteRowTitle(row)
  const [phase, setPhase] = useState<PeekPhase>('peek')
  const resolveImageUrl = usePassiveImageResolver()
  // Share must read the body synchronously inside the tap (share.ts), so it
  // is read as the peek opens.
  const { data: source } = useQuery({
    queryKey: ['note-peek-source', graph?.root, generation, row.path, row.mtime],
    queryFn: () => (generation === null ? null : readExistingNoteSource(row.path, generation)),
    enabled: generation !== null,
    gcTime: 30_000,
    retry: false,
  })

  // Settle the stack where it fits (CSS clamps it between the safe areas),
  // then lift it from the row's own spot to there. The dialog portals its
  // content in after the first commit, so this runs as the stack attaches;
  // the observer keeps the clamp right as the preview grows in.
  const lift = useCallback(
    (stack: HTMLDivElement | null) => {
      if (stack === null) {
        return
      }
      const measure = (): void => {
        stack.style.setProperty('--peek-height', `${stack.offsetHeight}px`)
      }
      stack.style.setProperty('--peek-anchor', `${target.anchorTop}px`)
      measure()
      const settledTop = stack.getBoundingClientRect().top
      stack.style.setProperty('--peek-from', `${target.anchorTop - settledTop}px`)
      stack.dataset.lifted = ''
      const observer = new ResizeObserver(measure)
      observer.observe(stack)
      return () => observer.disconnect()
    },
    [target.anchorTop],
  )

  const close = (next: PeekPhase = 'closing'): void => setPhase(next)

  const snippet = row.snippet.map((segment) => segment.text).join('')

  return (
    <>
      <Dialog
        open={phase === 'peek'}
        onOpenChange={(open) => {
          if (!open) {
            close()
          }
        }}
        onOpenChangeComplete={(open) => {
          if (!open && phase === 'closing') {
            onDismissed()
          }
        }}
      >
        <DialogContent
          showCloseButton={false}
          overlayClassName="bg-scrim/25 supports-backdrop-filter:backdrop-blur-md"
          className="block inset-0 h-full w-full max-w-none translate-x-0 translate-y-0 rounded-none bg-transparent p-0 shadow-none ring-0 data-open:zoom-in-100 data-closed:zoom-out-100"
          onClick={(event) => {
            if (event.target === event.currentTarget) {
              close()
            }
          }}
        >
          <DialogTitle className="sr-only">{title}</DialogTitle>
          {/* The stack spans the width but only its card and actions take a
              tap: the blur beside the actions closes the peek like any other. */}
          <div
            ref={lift}
            className="kore-note-peek pointer-events-none absolute inset-x-4 mx-auto flex max-w-md flex-col items-start gap-3 *:pointer-events-auto"
          >
            <div className="relative w-full overflow-hidden rounded-2xl bg-surface shadow-pop ring-1 ring-foreground/10">
              <button
                type="button"
                aria-label={`Open ${title}`}
                onClick={() => {
                  close()
                  onOpen(row.path)
                }}
                className="absolute inset-0 z-[1] rounded-2xl active:bg-surface-hover/40"
              />
              <div className="flex flex-col gap-2 p-4">
                <h2 className="line-clamp-2 text-lg font-semibold leading-snug text-text [overflow-wrap:anywhere]">
                  {title}
                </h2>
                {snippet === '' && row.propertyLine === undefined ? null : (
                  <NoteCardPreview
                    path={row.path}
                    mtime={row.mtime}
                    snippet={row.propertyLine ?? snippet}
                    resolveImageUrl={resolveImageUrl}
                    className="max-h-[40dvh]"
                  />
                )}
              </div>
            </div>
            <div
              role="group"
              aria-label="Note actions"
              className="kore-note-peek-menu w-64 rounded-2xl bg-popover p-1.5 text-popover-foreground shadow-md ring-1 ring-foreground/10"
            >
              <PeekAction
                icon={<ExternalLink />}
                label="Open"
                onPress={() => {
                  close()
                  onOpen(row.path)
                }}
              />
              <PeekAction
                icon={row.isPinned ? <PinOff /> : <Pin />}
                label={row.isPinned ? 'Unpin' : 'Pin'}
                onPress={() => {
                  close()
                  if (generation !== null) {
                    void toggleNotePinned(row.path, generation).catch(() => {})
                  }
                }}
              />
              {row.canDelete ? (
                <PeekAction icon={<FolderMove />} label="Move to…" onPress={() => close('move')} />
              ) : null}
              <PeekAction
                icon={<Link />}
                label="Copy Link"
                onPress={() => {
                  close()
                  void copyWikiLink(title)
                }}
              />
              <PeekAction
                icon={<Share />}
                label="Share"
                onPress={() => {
                  close()
                  void shareNote(row.path, source ?? snippet).catch(() => {})
                }}
              />
              {row.canDelete ? (
                <PeekAction
                  icon={<Trash />}
                  label="Delete"
                  destructive
                  onPress={() => close('delete')}
                />
              ) : null}
            </div>
          </div>
        </DialogContent>
      </Dialog>
      {phase === 'move' ? (
        <MoveToDrawer target={{ kind: 'note', path: row.path }} onClose={onDismissed} />
      ) : null}
      {phase === 'delete' ? (
        <NoteDeleteDialog
          path={row.path}
          open
          onOpenChange={(open) => {
            if (!open) {
              onDismissed()
            }
          }}
          onDeleted={() => onDeleted?.(row.path)}
        />
      ) : null}
    </>
  )
}

function PeekAction({
  icon,
  label,
  destructive = false,
  onPress,
}: {
  icon: ReactNode
  label: string
  destructive?: boolean
  onPress: () => void
}): ReactElement {
  return (
    <button
      type="button"
      onClick={onPress}
      className={cn(
        TOUCH_MENU_ITEM,
        'flex w-full items-center text-left active:bg-surface-hover [&_svg]:size-5 [&_svg]:shrink-0',
        destructive ? 'text-destructive' : 'text-text',
      )}
    >
      {icon}
      {label}
    </button>
  )
}

/** Put a `[[link]]` to the note on the clipboard, ready to paste into another note. */
async function copyWikiLink(title: string): Promise<void> {
  try {
    await navigator.clipboard.writeText(`[[${wikiLinkTargetForTitle(title)}]]`)
    toast.add({ type: 'success', title: 'Link copied' })
  } catch {
    toast.add({ type: 'error', title: 'Could not copy the link' })
  }
}

import { z } from 'zod'
import type { OpenPageTab, OpenTab } from '@kore/core'
import { tabsEqual } from '@/providers/open-tab'
import type { PaneDropZone, PanesValue } from '@/providers/panes-provider'

/**
 * What a tab drag means. One `DndContext` at the workspace frame sees the
 * strip and every pane, so the same drag-end event can mean "reorder the
 * strip" or "show this page in that pane, or beside it". Both payloads come off dnd-kit as `unknown`, and both are
 * validated here rather than trusted: the frame also sees drags the sidebar
 * never meant for it.
 */

/** A dragging tab pill: which pane it comes from, and which tab it is. */
export interface TabDragData {
  readonly kind: 'tab'
  readonly paneId: string
  readonly tab: OpenTab
}

/** One of a pane's drop regions: its middle, or an edge that opens a pane there. */
export interface ZoneDropData {
  readonly kind: 'zone'
  /** The pane, the main pane, or a split's root (its whole edge). */
  readonly nodeId: string
  readonly zone: PaneDropZone
}

export type TabDrop =
  | {
      readonly kind: 'reorder'
      readonly paneId: string
      readonly tab: OpenTab
      readonly target: OpenTab
    }
  | {
      readonly kind: 'move'
      readonly tab: OpenPageTab
      readonly to: { readonly nodeId: string; readonly zone: PaneDropZone }
    }

/** The droppable id of one zone. Unique per node, and parseable by prefix. */
export function zoneDropId(nodeId: string, zone: PaneDropZone): string {
  return `zone:${nodeId}:${zone}`
}

// `@kore/core` keeps its tab schema internal, so the payload is checked for
// the one thing that makes it a tab, its `kind` discriminant, and typed from
// the sortable's own declaration.
const tabShapeSchema = z.object({
  kind: z.enum([
    'note',
    'chat',
    'surface',
    'base',
    'canvas',
    'localGraph',
    'file',
    'library',
    'split',
  ]),
})
const openTabValueSchema = z.custom<OpenTab>((value) => tabShapeSchema.safeParse(value).success)

const tabDragSchema = z.object({
  kind: z.literal('tab'),
  paneId: z.string().min(1),
  tab: openTabValueSchema,
})

const zoneDropSchema = z.object({
  kind: z.literal('zone'),
  nodeId: z.string().min(1),
  zone: z.enum(['center', 'left', 'right', 'top', 'bottom']),
})

const dataRefSchema = z.object({ current: z.unknown() })

/** The payload dnd-kit parked behind a draggable's or droppable's data ref. */
function payloadOf(holder: { data: unknown }): unknown {
  const ref = dataRefSchema.safeParse(holder.data)
  return ref.success ? ref.data.current : undefined
}

/** The tab a drag carries, or null for a drag that is not a tab's. */
export function draggedTab(active: { data: unknown }): OpenTab | null {
  const drag = tabDragSchema.safeParse(payloadOf(active))
  return drag.success ? drag.data.tab : null
}

/**
 * Map a drag-end event to the one thing it asks for, or null when it asks for
 * nothing: a tab dropped on itself, a drag that ended over empty space, a
 * split tab dropped on a pane (a split cannot sit inside a pane), or a
 * payload from somewhere else entirely.
 */
export function resolveTabDrop(
  active: { data: unknown },
  over: { data: unknown } | null,
): TabDrop | null {
  const drag = tabDragSchema.safeParse(payloadOf(active))
  if (!drag.success || over === null) {
    return null
  }
  const payload = payloadOf(over)

  const zone = zoneDropSchema.safeParse(payload)
  if (zone.success) {
    const { tab } = drag.data
    if (tab.kind === 'split') {
      return null
    }
    return { kind: 'move', tab, to: { nodeId: zone.data.nodeId, zone: zone.data.zone } }
  }

  const target = tabDragSchema.safeParse(payload)
  if (!target.success || target.data.paneId !== drag.data.paneId) {
    return null
  }
  if (tabsEqual(drag.data.tab, target.data.tab)) {
    return null
  }
  return { kind: 'reorder', paneId: drag.data.paneId, tab: drag.data.tab, target: target.data.tab }
}

/** What `dropTab` needs of the chat session: nothing else of it is its business. */
export interface TabDropChat {
  readonly activeConversationId: string | null
  readonly openConversation: ((id: string) => Promise<void>) | undefined
}

/** What `dropTab` needs of the pane model. */
export type TabDropPanes = Pick<PanesValue, 'dropPage'>

/**
 * Carry out a resolved drop. A reorder is the strip's own business (it
 * monitors the same drag-end event), so only a move lands here. A chat tab
 * carries a conversation id but its route does not, so the session is
 * switched *before* the move: the target pane navigates to `{ kind: 'chat' }`
 * and would otherwise show whichever conversation was already active.
 */
export function dropTab(drop: TabDrop | null, chat: TabDropChat, panes: TabDropPanes): void {
  if (drop?.kind !== 'move') {
    return
  }
  const { tab } = drop
  if (
    tab.kind === 'chat' &&
    tab.conversationId !== chat.activeConversationId &&
    chat.openConversation !== undefined
  ) {
    const open = chat.openConversation
    void open(tab.conversationId).then(() => {
      panes.dropPage(tab, drop.to)
    })
    return
  }
  panes.dropPage(tab, drop.to)
}

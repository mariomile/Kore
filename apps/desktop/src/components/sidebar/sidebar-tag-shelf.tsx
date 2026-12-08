import { useMemo, useState, type ReactElement } from 'react'
import { filterTagTree, foldTag } from '@kore/core'
import { Pin, PinOff } from '@/components/icons'
import { TagConfigDialog } from '@/components/tags/tag-config-dialog'
import {
  ContextMenu,
  ContextMenuContent,
  ContextMenuItem,
  ContextMenuTrigger,
} from '@/components/ui/context-menu'
import { useTagIcons } from '@/hooks/use-tag-icons'
import { useTypeShelves } from '@/hooks/use-type-shelves'
import { useVaultPins } from '@/hooks/use-vault-pins'
import { useRouter } from '@/routing/router'
import { SidebarSortableSection } from './sidebar-sortable-section'
import { TOP_TAG_KEY_ATTRIBUTE, TagRow, type TagTreeContext } from './sidebar-tag-row'
import { sidebarTreePadding } from './sidebar-row-style'
import { useSessionExpanded } from './use-session-expanded'

interface SidebarTagShelfProps {
  /** Which half of the tag tree this shelf lists. */
  shelf: 'types' | 'tags'
}

/**
 * One of the sidebar's two tag shelves. Types lists the configured tags, what
 * a note is (each carrying any unconfigured sub-tags beneath it); Tags lists
 * every other tag, what a note is about, nested on `/`. Both open the tag's
 * page, and hovering a row reveals its configure button; right-clicking a
 * type pins it to the sidebar. A shelf with nothing
 * to list hides itself.
 */
export function SidebarTagShelf({ shelf }: SidebarTagShelfProps): ReactElement | null {
  const shelves = useTypeShelves()
  const nodes = shelves[shelf]
  const icons = useTagIcons()
  const { route, navigate } = useRouter()
  const [configuring, setConfiguring] = useState<string | null>(null)
  const [expanded, toggle] = useSessionExpanded(`kore.workspace-sidebar.${shelf}.expanded`)
  const pins = useVaultPins()
  const [menuType, setMenuType] = useState<string | null>(null)
  const [query, setQuery] = useState('')
  const filtered = useMemo(() => filterTagTree(nodes, query), [nodes, query])

  if (nodes.length === 0) {
    return null
  }

  // While filtering, every match's parents open on their own; clearing the
  // field goes back to what the user had expanded.
  const context: TagTreeContext = {
    expanded:
      filtered === null || filtered.expand.length === 0
        ? expanded
        : new Set([...expanded, ...filtered.expand]),
    toggle,
    activeKey:
      route.kind === 'allNotes' && route.filter.kind === 'tag' ? foldTag(route.filter.tag) : null,
    icons,
    open: (tag: string) => navigate({ kind: 'allNotes', filter: { kind: 'tag', tag } }),
    configure: setConfiguring,
  }

  const list =
    filtered === null ? (
      <p
        className="mt-2 text-xs text-text-muted"
        style={{ paddingLeft: sidebarTreePadding(0, true) }}
      >
        {shelf === 'types' ? 'No type matches' : 'No tag matches'}
      </p>
    ) : (
      <ul className="mt-2 flex flex-col space-y-px">
        {filtered.nodes.map((node) => (
          <TagRow key={node.key} node={node} depth={0} context={context} />
        ))}
      </ul>
    )
  const menuPinned = menuType !== null && pins.isPinned({ type: menuType })

  return (
    <SidebarSortableSection
      id={shelf}
      search={{
        value: query,
        onChange: setQuery,
        label: shelf === 'types' ? 'Filter types' : 'Filter tags',
      }}
    >
      {shelf === 'types' ? (
        // A type (a top-level row) pins to the sidebar; sub-tags have no menu.
        <ContextMenu>
          <ContextMenuTrigger
            render={<div className="contents" />}
            onContextMenuCapture={(event) => {
              const row = (event.target as Element).closest?.(
                `[${CSS.escape(TOP_TAG_KEY_ATTRIBUTE)}]`,
              )
              const key = row?.getAttribute(TOP_TAG_KEY_ATTRIBUTE) ?? null
              if (key === null) {
                event.stopPropagation()
                return
              }
              setMenuType(key)
            }}
          >
            {list}
          </ContextMenuTrigger>
          <ContextMenuContent>
            <ContextMenuItem
              onClick={() => {
                if (menuType !== null) {
                  pins.toggle({ type: menuType })
                }
              }}
            >
              {menuPinned ? <PinOff aria-hidden /> : <Pin aria-hidden />}
              {menuPinned ? 'Unpin from Sidebar' : 'Pin to Sidebar'}
            </ContextMenuItem>
          </ContextMenuContent>
        </ContextMenu>
      ) : (
        list
      )}
      {configuring !== null ? (
        <TagConfigDialog tag={configuring} onClose={() => setConfiguring(null)} />
      ) : null}
    </SidebarSortableSection>
  )
}

import type { ReactElement } from 'react'
import { tagDisplayName, type TagTreeNode } from '@kore/core'
import { Settings } from '@/components/icons'
import { TagIcon } from '@/components/tags/tag-icon'
import { cn } from '@/lib/utils'
import { SidebarIconSlot } from './sidebar-icon-slot'
import {
  SIDEBAR_ROW_HEIGHT_CLASS,
  SIDEBAR_TREE_ROW_CLASS,
  sidebarRowState,
  sidebarTreePadding,
} from './sidebar-row-style'
import { SidebarTreeIcon } from './sidebar-tree-icon'

/** Marks a top-level row with its folded tag, for the shelf's context menu. */
export const TOP_TAG_KEY_ATTRIBUTE = 'data-top-tag-key'

/** What every row of one tag tree shares: expansion, selection and actions. */
export interface TagTreeContext {
  expanded: ReadonlySet<string>
  toggle: (key: string) => void
  activeKey: string | null
  icons: ReadonlyMap<string, string>
  open: (tag: string) => void
  configure: (tag: string) => void
}

interface TagRowProps {
  node: TagTreeNode
  depth: number
  context: TagTreeContext
}

/**
 * One row of a sidebar tag tree (the Types and Tags shelves): its icon, name
 * and note count, a chevron when it has sub-tags, and a configure button on
 * hover.
 */
export function TagRow({ node, depth, context }: TagRowProps): ReactElement {
  const active = node.key === context.activeKey
  const hasChildren = node.children.length > 0
  const isOpen = hasChildren && context.expanded.has(node.key)
  // The selected row tints its glyph accent, as the nav rows do.
  const icon = (
    <TagIcon
      icon={context.icons.get(node.key)}
      className={cn('size-3.5', active && 'text-accent')}
      emojiClassName="text-xs"
    />
  )
  return (
    <li>
      <div
        {...(depth === 0 ? { [TOP_TAG_KEY_ATTRIBUTE]: node.key } : {})}
        className={cn(
          SIDEBAR_TREE_ROW_CLASS,
          SIDEBAR_ROW_HEIGHT_CLASS,
          'group relative flex w-full items-center gap-3 rounded-md leading-5 transition-colors duration-[50ms]',
          sidebarRowState(active),
        )}
        style={{ paddingLeft: sidebarTreePadding(depth) }}
      >
        {hasChildren ? (
          <SidebarTreeIcon
            icon={icon}
            open={isOpen}
            toggle={{
              label: `${isOpen ? 'Collapse' : 'Expand'} #${node.tag}`,
              onToggle: () => context.toggle(node.key),
            }}
          />
        ) : null}
        <button
          type="button"
          onClick={() => context.open(node.tag)}
          className="flex min-w-0 flex-1 items-center gap-3 self-stretch text-left"
        >
          {hasChildren ? null : <SidebarIconSlot>{icon}</SidebarIconSlot>}
          <span className="min-w-0 flex-1 truncate text-xs font-medium">
            {tagDisplayName(node.name)}
          </span>
          {/* The count waits for hover, focus or selection, then sits left of the gear. */}
          <span
            className={cn(
              'shrink-0 pr-7 text-2xs tabular-nums text-text-muted transition-opacity duration-150',
              !active && 'opacity-0 group-hover:opacity-100 group-focus-within:opacity-100',
            )}
          >
            {node.count}
          </span>
        </button>
        <button
          type="button"
          aria-label={`Configure #${node.tag}`}
          onClick={() => context.configure(node.tag)}
          className="absolute right-1.5 top-1/2 flex size-4 -translate-y-1/2 items-center justify-center rounded-sm text-text-muted opacity-0 transition-[color,background-color,opacity] duration-150 ease-swift hover:bg-surface-active hover:text-text focus-visible:opacity-100 group-hover:opacity-100"
        >
          <Settings aria-hidden className="size-3" />
        </button>
      </div>
      {isOpen ? (
        <ul className="mt-px flex flex-col space-y-px">
          {node.children.map((child) => (
            <TagRow key={child.key} node={child} depth={depth + 1} context={context} />
          ))}
        </ul>
      ) : null}
    </li>
  )
}

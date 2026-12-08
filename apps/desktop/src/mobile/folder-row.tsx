import type { CSSProperties, ReactElement, ReactNode, Ref } from 'react'
import { Check, ChevronRight, Folder } from '@/components/icons'
import { cn } from '@/lib/utils'

/** How far each tree level steps in, in px: half the folder tile. */
const TREE_INDENT = 18

/**
 * One folder as an iPhone list row, the Files app's shape: a tile with the
 * glyph, the name over a muted detail line, then a check or a trailing mark.
 * Shared by the folder page's subfolder list and the folder pickers, so every
 * folder row on the phone is the same height and type. In a picker's tree it
 * steps in by its depth and ends with a disclosure that opens its subfolders.
 */
interface FolderRowProps {
  /** The tile's glyph; a folder unless the row offers something else. */
  icon?: ReactElement
  name: string
  /** The parent folder's path under the name; hidden at the root. */
  detail?: string | undefined
  /** The current folder: highlighted and checked. */
  checked?: boolean
  /** What the check says to assistive tech (a picked note, not a folder). */
  checkedLabel?: string
  /** What sits at the row's end when it isn't checked (a chevron that drills in). */
  trailing?: ReactElement | undefined
  onPress: () => void
  /**
   * A row of a picker's tree: its depth, and whether its subfolders show.
   * `onToggle` is absent on a folder without subfolders, which keeps the
   * disclosure's room so names and checks line up down the tree.
   */
  tree?: { depth: number; expanded: boolean; onToggle?: (() => void) | undefined } | undefined
  /** Buttons beside the row's own, at its end (an edit mode's unpin and reorder handle). */
  actions?: ReactNode
  /** The list item's ref and style, for a row that drags to reorder. */
  itemRef?: Ref<HTMLLIElement>
  itemStyle?: CSSProperties
}

export function FolderRow({
  icon = <Folder className="size-[18px]" />,
  name,
  detail,
  checked = false,
  checkedLabel = 'Current folder',
  trailing,
  onPress,
  tree,
  actions,
  itemRef,
  itemStyle,
}: FolderRowProps): ReactElement {
  return (
    <li
      ref={itemRef}
      className="flex items-center"
      style={
        tree === undefined
          ? itemStyle
          : { ...itemStyle, paddingInlineStart: tree.depth * TREE_INDENT }
      }
    >
      <button
        type="button"
        onClick={onPress}
        aria-current={checked ? 'true' : undefined}
        className={cn(
          'flex min-h-14 min-w-0 flex-1 items-center gap-3 rounded-xl px-2 text-left transition-colors active:bg-surface-hover',
          checked && 'bg-surface-hover',
        )}
      >
        <span className="flex size-9 shrink-0 items-center justify-center rounded-lg bg-surface-hover text-text-muted">
          {icon}
        </span>
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="truncate text-base">{name}</span>
          {detail !== undefined && detail !== '' ? (
            <span className="truncate text-[13px] text-text-muted">{detail}</span>
          ) : null}
        </span>
        {checked ? (
          <Check aria-label={checkedLabel} className="size-4 shrink-0 text-accent" />
        ) : (
          trailing
        )}
      </button>
      {actions}
      {tree === undefined ? null : tree.onToggle === undefined ? (
        <span aria-hidden className="size-11 shrink-0" />
      ) : (
        <button
          type="button"
          onClick={tree.onToggle}
          aria-expanded={tree.expanded}
          aria-label={`${tree.expanded ? 'Hide' : 'Show'} folders in ${name}`}
          className="flex size-11 shrink-0 items-center justify-center rounded-full text-text-muted transition-colors active:bg-surface-hover"
        >
          <ChevronRight
            aria-hidden
            className={cn(
              'size-4 transition-transform duration-150 ease-swift motion-reduce:transition-none',
              tree.expanded && 'rotate-90',
            )}
          />
        </button>
      )}
    </li>
  )
}

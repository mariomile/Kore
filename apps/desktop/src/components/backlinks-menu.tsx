import type { ReactElement } from 'react'
import { MoreHorizontal } from '@/components/icons'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import { useBacklinkSortMenu } from '@/hooks/use-backlink-sort-menu'

interface BacklinksMenuProps {
  /** Expand (`true`) or collapse every group of the section. */
  onSetAll: (expanded: boolean) => void
}

/**
 * The incoming-backlinks "⋯" menu on the Mac: Expand all / Collapse all, then
 * the sorts. The active sort carries an arrow for its direction; choosing it
 * again flips the direction. The iPhone section opens the same rows in a
 * sheet (`BacklinksMenuSheet`).
 */
export function BacklinksMenu({ onSetAll }: BacklinksMenuProps): ReactElement {
  const { rows, DirectionIcon, directionLabel, pick } = useBacklinkSortMenu()
  return (
    <DropdownMenu>
      <DropdownMenuTrigger
        render={
          <button
            type="button"
            aria-label="Backlinks options"
            title="Backlinks options"
            className="flex size-6 shrink-0 items-center justify-center rounded-full bg-surface-hover text-text-muted transition-colors hover:bg-surface-active hover:text-text data-[popup-open]:bg-surface-active data-[popup-open]:text-text"
          />
        }
      >
        <MoreHorizontal aria-hidden className="size-3.5" />
      </DropdownMenuTrigger>
      <DropdownMenuContent align="start" className="w-auto min-w-56 p-1">
        <DropdownMenuGroup>
          <DropdownMenuItem onClick={() => onSetAll(true)}>Expand all</DropdownMenuItem>
          <DropdownMenuItem onClick={() => onSetAll(false)}>Collapse all</DropdownMenuItem>
        </DropdownMenuGroup>
        <DropdownMenuGroup className="mt-2">
          {rows.map(({ field, label, active }) => (
            <DropdownMenuItem
              key={field}
              closeOnClick={false}
              aria-checked={active}
              role="menuitemradio"
              onClick={() => pick(field)}
            >
              <span className="flex-1">{label}</span>
              {active ? (
                <DirectionIcon
                  aria-label={directionLabel}
                  className="size-3.5 text-text-secondary"
                />
              ) : null}
            </DropdownMenuItem>
          ))}
        </DropdownMenuGroup>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

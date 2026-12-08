import type { ReactElement } from 'react'
import { Search } from '@/components/icons'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { keybindingFor } from '@/lib/commands/app-commands'
import { cn } from '@/lib/utils'

const PALETTE_BINDING = keybindingFor('palette.open')

/**
 * The sidebar's search field: a pill holding the title-bar band's left edge
 * that opens the one ⌘K surface (the palette does the typing). It reads as a
 * field, names its shortcut on its face, and fills the band so the row above
 * the icon nav is never empty space.
 */
export function SidebarSearch({ onOpen }: { onOpen: () => void }): ReactElement {
  return (
    <button
      type="button"
      aria-label="Search"
      onClick={onOpen}
      className={cn(
        'flex h-8 min-w-0 flex-1 items-center gap-2 rounded-full bg-surface-hover pr-3 pl-2.5 text-left text-text-muted outline-none',
        'transition-colors duration-150 ease-swift hover:bg-surface-active hover:text-text-secondary',
        'focus-visible:ring-2 focus-visible:ring-accent/40',
      )}
    >
      <Search aria-hidden className="size-3.5 flex-none" />
      <span className="min-w-0 flex-1 truncate text-xs">Search</span>
      {PALETTE_BINDING !== null ? <ShortcutKeys binding={PALETTE_BINDING} ghost /> : null}
    </button>
  )
}

import { useState, type ReactElement } from 'react'
import { Search } from '@/components/icons'
import { Input } from '@/components/ui/input'

interface ExpandingSearchProps {
  value: string
  onChange: (value: string) => void
  /** The button's and the field's accessible name ("Search tasks"). */
  label: string
  placeholder: string
}

/**
 * A toolbar search that is a round icon button until it is used, so a
 * title, view tabs and controls share one row (Mario, 2026-12-06): the
 * Tasks bar and a type's table. It opens into the filled pill on click and
 * stays open while it holds a query; emptied and left, it folds back to the
 * icon. Esc clears and folds.
 */
export function ExpandingSearch({
  value,
  onChange,
  label,
  placeholder,
}: ExpandingSearchProps): ReactElement {
  const [open, setOpen] = useState(false)

  if (!open && value === '') {
    return (
      <button
        type="button"
        aria-label={label}
        title={placeholder}
        onClick={() => setOpen(true)}
        className="app-icon-button window-drag-control mx-1 text-text-muted hover:text-text"
      >
        <Search aria-hidden className="size-4" />
      </button>
    )
  }

  return (
    <div className="window-drag-control relative mx-2 w-40 min-w-24 shrink">
      <Search
        aria-hidden
        className="pointer-events-none absolute left-2.5 top-1/2 size-3.5 -translate-y-1/2 text-text-muted"
      />
      <Input
        // Opened by the icon: the field takes the caret at once.
        autoFocus={open}
        value={value}
        onChange={(event) => onChange(event.target.value)}
        // Shown for a query set elsewhere (a tag chip): erasing it while
        // typing must not fold the field under the caret.
        onFocus={() => setOpen(true)}
        onBlur={() => {
          if (value.trim() === '') {
            onChange('')
            setOpen(false)
          }
        }}
        onKeyDown={(event) => {
          if (event.key === 'Escape') {
            event.stopPropagation()
            onChange('')
            setOpen(false)
          }
        }}
        placeholder={placeholder}
        aria-label={label}
        className="h-7 rounded-full border-none bg-surface-hover pl-8 text-[13px] font-medium shadow-none dark:bg-surface-hover"
      />
    </div>
  )
}

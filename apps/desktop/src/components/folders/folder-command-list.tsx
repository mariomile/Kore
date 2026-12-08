import { useState, type KeyboardEvent, type ReactElement } from 'react'
import { ChevronRight, Folder, FolderPlus } from '@/components/icons'
import {
  Command,
  CommandEmpty,
  CommandGroup,
  CommandInput,
  CommandItem,
  CommandList,
} from '@/components/ui/command'
import type { FolderOption, SuggestedFolder } from '@/lib/folders/folder-options'
import type { FirstFolderRow, FolderChoices } from '@/lib/folders/use-folder-choices'
import { cn } from '@/lib/utils'

/** How far each tree level steps in, in px: a folder icon and its gap. */
const TREE_INDENT = 24
const FIRST = 'first'

interface FolderCommandListProps {
  choices: FolderChoices
  /** The accessible name of the list. */
  label: string
  placeholder: string
  /** The folder chosen now, checked wherever it shows; null when `first` is. */
  current: string | null
  first: FirstFolderRow
  /** One-tap folders above the tree while nothing is typed. */
  suggestions: readonly SuggestedFolder[]
  onChoose: (path: string) => void
  className?: string
}

/**
 * The body of every folder picker on the Mac (the Move to… dialog, a type's
 * folder popover): a search field over the suggestions and the folder tree
 * (top level first; the chevron at a row's end, → and ← open and close a folder), or once
 * something is typed the matching folders best first, each as its name beside
 * its parent's path. Typing a path no folder has offers New folder.
 */
export function FolderCommandList({
  choices,
  label,
  placeholder,
  current,
  first,
  suggestions,
  onChoose,
  className,
}: FolderCommandListProps): ReactElement {
  const searching = choices.query !== ''
  const [highlighted, setHighlighted] = useState('')
  const onKeyDown = (event: KeyboardEvent): void => {
    if (searching || (event.key !== 'ArrowRight' && event.key !== 'ArrowLeft')) {
      return
    }
    const row = choices.rows.find((candidate) => candidate.path === highlighted)
    if (row?.hasChildren && row.expanded === (event.key === 'ArrowLeft')) {
      event.preventDefault()
      choices.toggle(row.path)
    }
  }
  return (
    <Command
      label={label}
      shouldFilter={false}
      value={highlighted}
      onValueChange={setHighlighted}
      onKeyDown={onKeyDown}
      className={className}
    >
      <CommandInput
        placeholder={placeholder}
        value={choices.query}
        onValueChange={choices.setQuery}
      />
      <CommandList>
        <CommandEmpty>{choices.problem ?? 'No folders'}</CommandEmpty>
        {!searching && suggestions.length > 0 ? (
          <CommandGroup heading="Suggested">
            {suggestions.map((option) => (
              <CommandItem
                key={option.path}
                value={`suggested:${option.path}`}
                data-checked={option.path === current}
                onSelect={() => onChoose(option.path)}
              >
                <FolderLabel option={option} detail={option.detail ?? option.parent} />
              </CommandItem>
            ))}
          </CommandGroup>
        ) : null}
        <CommandGroup heading={!searching && suggestions.length > 0 ? 'All folders' : undefined}>
          {searching ? (
            choices.matches.map((option) => (
              <CommandItem
                key={option.path}
                value={option.path}
                data-checked={option.path === current}
                onSelect={() => onChoose(option.path)}
              >
                <FolderLabel option={option} detail={option.parent} />
              </CommandItem>
            ))
          ) : (
            <>
              <CommandItem value={FIRST} data-checked={first.checked} onSelect={first.onChoose}>
                <Folder aria-hidden className="text-text-muted" />
                <span className="shrink-0">{first.name}</span>
                {first.detail === undefined ? null : (
                  <span className="min-w-0 truncate text-xs text-text-muted">{first.detail}</span>
                )}
              </CommandItem>
              {choices.rows.map((row) => (
                <CommandItem
                  key={row.path}
                  value={row.path}
                  data-checked={row.path === current}
                  aria-expanded={row.hasChildren ? row.expanded : undefined}
                  onSelect={() => onChoose(row.path)}
                  style={{ paddingInlineStart: 8 + row.depth * TREE_INDENT }}
                >
                  <Folder aria-hidden className="text-text-muted" />
                  <span className="min-w-0 flex-1 truncate">{row.name}</span>
                  {row.hasChildren ? (
                    <button
                      type="button"
                      tabIndex={-1}
                      aria-label={`${row.expanded ? 'Hide' : 'Show'} folders in ${row.name}`}
                      onPointerDown={(event) => event.preventDefault()}
                      onClick={(event) => {
                        event.stopPropagation()
                        choices.toggle(row.path)
                      }}
                      className="flex size-6 shrink-0 items-center justify-center rounded-full text-text-muted hover:bg-surface-active hover:text-text"
                    >
                      <ChevronRight
                        aria-hidden
                        className={cn(
                          'size-3.5 transition-transform duration-150 ease-swift motion-reduce:transition-none',
                          row.expanded && 'rotate-90',
                        )}
                      />
                    </button>
                  ) : null}
                </CommandItem>
              ))}
            </>
          )}
        </CommandGroup>
        {choices.newFolder !== null ? (
          <CommandGroup>
            <CommandItem
              value={`new:${choices.newFolder}`}
              onSelect={() => onChoose(choices.newFolder!)}
            >
              <FolderPlus aria-hidden className="text-accent" />
              <span className="truncate">
                New folder <span className="font-medium">{choices.newFolder}</span>
              </span>
            </CommandItem>
          </CommandGroup>
        ) : null}
      </CommandList>
    </Command>
  )
}

/** A folder row's icon, name and a muted line beside it (its parent path). */
function FolderLabel({ option, detail }: { option: FolderOption; detail: string }): ReactElement {
  return (
    <>
      <Folder aria-hidden className="text-text-muted" />
      <span className="shrink-0">{option.name}</span>
      {detail !== '' ? (
        <span className="min-w-0 truncate text-xs text-text-muted">{detail}</span>
      ) : null}
    </>
  )
}

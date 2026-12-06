import type { ReactElement } from 'react'
import { FolderPlus } from '@/components/icons'
import type { SuggestedFolder } from '@/lib/folders/folder-options'
import type { FirstFolderRow, FolderChoices } from '@/lib/folders/use-folder-choices'
import { FolderRow } from '@/mobile/folder-row'
import { SearchInput } from '@/mobile/search-input'

interface FolderChooserListProps {
  choices: FolderChoices
  /** The folder chosen now, checked wherever it shows; null when `first` is. */
  current: string | null
  first: FirstFolderRow
  /** One-tap folders above the tree while nothing is typed. */
  suggestions: readonly SuggestedFolder[]
  onChoose: (path: string) => void
}

/**
 * The body of every folder picker on the iPhone (Move to…, a type's folder):
 * a search field, then the suggestions and the folder tree (top level first,
 * a disclosure opens a folder's subfolders), or once something is typed the
 * matching folders best first, each as its name over its parent's path.
 * Typing a path no folder has offers New folder.
 */
export function FolderChooserList({
  choices,
  current,
  first,
  suggestions,
  onChoose,
}: FolderChooserListProps): ReactElement {
  const searching = choices.query !== ''
  return (
    <>
      <SearchInput
        placeholder="Find or create a folder…"
        aria-label="Find a folder"
        value={choices.query}
        onValueChange={choices.setQuery}
      />
      <div className="-mx-2 min-h-0 flex-1 overflow-y-auto pt-2 pb-6">
        {!searching && suggestions.length > 0 ? (
          <>
            <SectionLabel>Suggested</SectionLabel>
            <ul aria-label="Suggested folders" className="pb-2">
              {suggestions.map((option) => (
                <FolderRow
                  key={option.path}
                  name={option.name}
                  detail={option.detail ?? option.parent}
                  checked={option.path === current}
                  onPress={() => onChoose(option.path)}
                />
              ))}
            </ul>
            <SectionLabel>All folders</SectionLabel>
          </>
        ) : null}
        <ul aria-label="Folders">
          {searching ? (
            choices.matches.map((option) => (
              <FolderRow
                key={option.path}
                name={option.name}
                detail={option.parent}
                checked={option.path === current}
                onPress={() => onChoose(option.path)}
              />
            ))
          ) : (
            <>
              <FolderRow
                name={first.name}
                detail={first.detail}
                checked={first.checked}
                onPress={first.onChoose}
              />
              {choices.rows.map((row) => (
                <FolderRow
                  key={row.path}
                  name={row.name}
                  checked={row.path === current}
                  onPress={() => onChoose(row.path)}
                  tree={{
                    depth: row.depth,
                    expanded: row.expanded,
                    onToggle: row.hasChildren ? () => choices.toggle(row.path) : undefined,
                  }}
                />
              ))}
            </>
          )}
          {choices.newFolder !== null ? (
            <FolderRow
              icon={<FolderPlus className="size-[18px] text-accent" />}
              name={`New folder “${choices.newFolder}”`}
              onPress={() => onChoose(choices.newFolder!)}
            />
          ) : null}
          {searching && choices.newFolder === null && choices.matches.length === 0 ? (
            <li className="px-2 py-6 text-center text-sm text-text-muted">
              {choices.problem ?? 'No folders'}
            </li>
          ) : null}
        </ul>
      </div>
    </>
  )
}

function SectionLabel({ children }: { children: string }): ReactElement {
  return <h3 className="px-2 pt-2 pb-1 text-[13px] font-medium text-text-muted">{children}</h3>
}

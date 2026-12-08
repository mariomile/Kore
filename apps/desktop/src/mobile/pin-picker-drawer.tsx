import type { ReactElement, ReactNode } from 'react'
import { foldTag, tagDisplayName, type VaultPin } from '@kore/core'
import { TagIcon } from '@/components/tags/tag-icon'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { useTagIcons } from '@/hooks/use-tag-icons'
import { useTypeShelves } from '@/hooks/use-type-shelves'
import type { VaultPins } from '@/hooks/use-vault-pins'
import { useFolderChoices } from '@/lib/folders/use-folder-choices'
import { haptic } from '@/lib/haptics'
import { FolderRow } from '@/mobile/folder-row'
import { SearchInput } from '@/mobile/search-input'

interface PinPickerDrawerProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  pins: VaultPins
}

/**
 * The Notes home's "Add folder or type" sheet: the vault's types, then its
 * folder tree, each checked while pinned. A tap pins or unpins at once and
 * the sheet stays open, so several go in one visit. The field narrows both
 * lists.
 */
export function PinPickerDrawer({ open, onOpenChange, pins }: PinPickerDrawerProps): ReactElement {
  const choices = useFolderChoices({})
  const { types } = useTypeShelves()
  const icons = useTagIcons()
  const searching = choices.query !== ''
  const needle = foldTag(choices.query)
  const shownTypes = searching ? types.filter((type) => type.key.includes(needle)) : types
  const folders = searching
    ? choices.matches.map((option) => ({
        ...option,
        depth: 0,
        hasChildren: false,
        expanded: false,
      }))
    : choices.rows
  const toggle = (pin: VaultPin): void => {
    haptic('selection')
    pins.toggle(pin)
  }

  return (
    <Drawer
      open={open}
      onOpenChange={(next) => {
        if (!next) {
          choices.setQuery('')
        }
        onOpenChange(next)
      }}
    >
      <DrawerContent className="h-[85dvh]">
        <DrawerTitle className="px-12 text-center text-[17px] font-semibold">
          Add to Pinned
        </DrawerTitle>
        <DrawerBody className="flex min-h-0 flex-1 flex-col px-4">
          <SearchInput
            placeholder="Find a folder or type…"
            aria-label="Find a folder or type"
            value={choices.query}
            onValueChange={choices.setQuery}
          />
          <div className="-mx-2 min-h-0 flex-1 overflow-y-auto pt-2 pb-6">
            {shownTypes.length > 0 ? (
              <>
                <SectionLabel>Types</SectionLabel>
                <ul aria-label="Types" className="pb-2">
                  {shownTypes.map((type) => (
                    <FolderRow
                      key={type.key}
                      icon={
                        <TagIcon
                          icon={icons.get(type.key)}
                          className="size-[18px]"
                          emojiClassName="text-base"
                        />
                      }
                      name={tagDisplayName(type.name)}
                      checked={pins.isPinned({ type: type.key })}
                      checkedLabel="Pinned"
                      onPress={() => toggle({ type: type.key })}
                    />
                  ))}
                </ul>
              </>
            ) : null}
            {folders.length > 0 ? <SectionLabel>Folders</SectionLabel> : null}
            <ul aria-label="Folders">
              {folders.map((row) => (
                <FolderRow
                  key={row.path}
                  name={row.name}
                  detail={searching ? row.parent : undefined}
                  checked={pins.isPinned({ folder: row.path })}
                  checkedLabel="Pinned"
                  onPress={() => toggle({ folder: row.path })}
                  tree={
                    searching
                      ? undefined
                      : {
                          depth: row.depth,
                          expanded: row.expanded,
                          onToggle: row.hasChildren ? () => choices.toggle(row.path) : undefined,
                        }
                  }
                />
              ))}
            </ul>
            {searching && shownTypes.length === 0 && folders.length === 0 ? (
              <p className="px-2 py-6 text-center text-sm text-text-muted">
                No folder or type matches
              </p>
            ) : null}
          </div>
        </DrawerBody>
      </DrawerContent>
    </Drawer>
  )
}

function SectionLabel({ children }: { children: ReactNode }): ReactElement {
  return <h3 className="px-2 pt-2 pb-1 text-[13px] font-medium text-text-muted">{children}</h3>
}

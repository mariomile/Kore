import type { ReactElement } from 'react'
import { folderDisplayName } from '@kore/core'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import type { MoveTarget } from '@/lib/folders/use-folder-operations'
import { useFolderPicker } from '@/lib/folders/use-folder-picker'
import { haptic } from '@/lib/haptics'
import { FolderChooserList } from '@/mobile/folder-chooser-list'

interface MoveToDrawerProps {
  /** The note or folder to move; null keeps the sheet closed. */
  target: MoveTarget | null
  onClose: () => void
}

/**
 * The iPhone's Move to…, the Mac picker as a sheet: a search field, then the
 * suggestions and the folder tree opened down to the current folder, which
 * is checked. Typing a path no folder has offers New folder. Opens from a
 * note's ⋯ and from a folder page's ⋯.
 */
export function MoveToDrawer({ target, onClose }: MoveToDrawerProps): ReactElement {
  const picker = useFolderPicker(target)
  const finish = (destination: string): void => {
    haptic('success')
    onClose()
    picker.choose(destination)
  }
  return (
    <Drawer
      open={target !== null}
      onOpenChange={(open) => {
        if (!open) {
          picker.setQuery('')
          onClose()
        }
      }}
    >
      <DrawerContent className="h-[85dvh]">
        <DrawerTitle className="truncate px-12 text-center text-[17px] font-semibold">
          {target?.kind === 'folder' ? `Move “${folderDisplayName(target.path)}”` : 'Move to'}
        </DrawerTitle>
        <DrawerBody className="flex min-h-0 flex-1 flex-col px-4">
          <FolderChooserList
            choices={picker}
            current={picker.current === '' ? null : picker.current}
            first={{
              name: 'Vault root',
              checked: picker.current === '',
              onChoose: () => finish(''),
            }}
            suggestions={picker.suggestions}
            onChoose={finish}
          />
        </DrawerBody>
      </DrawerContent>
    </Drawer>
  )
}

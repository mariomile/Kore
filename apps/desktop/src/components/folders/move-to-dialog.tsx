import type { ReactElement } from 'react'
import { folderDisplayName } from '@kore/core'
import { CommandDialog } from '@/components/ui/command'
import { FolderCommandList } from '@/components/folders/folder-command-list'
import { closeMoveTo, useMoveToTarget } from '@/lib/folders/move-to-store'
import { useFolderPicker } from '@/lib/folders/use-folder-picker'
import type { MoveTarget } from '@/lib/folders/use-folder-operations'

/**
 * The Mac's Move to…: one searchable folder tree for a note (its context
 * menu, the palette) or a folder (the sidebar's folder menu), opened down to
 * the current folder, which is checked; typing a path no folder has offers
 * to create it. The move carries open editors and rewrites path links.
 */
export function MoveToDialog(): ReactElement | null {
  const target = useMoveToTarget()
  return target === null ? null : (
    <MoveToPicker key={`${target.kind}:${target.path}`} target={target} />
  )
}

function MoveToPicker({ target }: { target: MoveTarget }): ReactElement {
  const picker = useFolderPicker(target)
  const close = (): void => {
    picker.setQuery('')
    closeMoveTo()
  }
  const finish = (destination: string): void => {
    closeMoveTo()
    picker.choose(destination)
  }
  const subject = target.kind === 'folder' ? `“${folderDisplayName(target.path)}”` : 'note'
  return (
    <CommandDialog
      open
      onOpenChange={(open) => {
        if (!open) {
          close()
        }
      }}
      title={`Move ${subject} to`}
      description="Choose the folder to move to, or type a new one"
    >
      <FolderCommandList
        choices={picker}
        label="Move to folder"
        placeholder={`Move ${subject} to…`}
        current={picker.current === '' ? null : picker.current}
        first={{ name: 'Vault root', checked: picker.current === '', onChoose: () => finish('') }}
        suggestions={picker.suggestions}
        onChoose={finish}
      />
    </CommandDialog>
  )
}

import type { ReactElement } from 'react'
import { typeHomeFolder, withTypeHomeFolder } from '@kore/core'
import { haptic } from '@/lib/haptics'
import { FolderChooserList } from '@/mobile/folder-chooser-list'
import { useTypeFolderChoices } from './use-type-folder-choices'

/**
 * The phone sheet's Folder page for a type, pushed from the Folder row like
 * the field page: Default folder, the folders the type's notes already live
 * in, then every folder as a tree, with search. A tap chooses and goes back.
 */
export function TagFolderPage({
  tag,
  folder,
  onChange,
  onDone,
}: {
  tag: string
  /** The type's `folder:` as stored (may end in `/{title}`), or null. */
  folder: string | null
  onChange: (folder: string | null) => void
  onDone: () => void
}): ReactElement {
  const base = folder === null ? null : typeHomeFolder(folder)
  const choices = useTypeFolderChoices(tag, base)
  const choose = (next: string | null): void => {
    haptic('selection')
    onChange(withTypeHomeFolder(folder, next))
    onDone()
  }
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <FolderChooserList
        choices={choices}
        current={base}
        first={{
          name: 'Default folder',
          detail: choices.defaultDetail,
          checked: base === null,
          onChoose: () => choose(null),
        }}
        suggestions={choices.suggestions}
        onChoose={choose}
      />
    </div>
  )
}

import { useCallback } from 'react'
import { useSettings } from '@/providers/settings-provider'

/**
 * Whether a folder page lists its subfolders' notes too. Off unless the user
 * turned it on for that folder (see `folderPagesWithSubfolders`): a folder
 * shows its subfolders as cards and only its own notes, and a subfolder's
 * notes appear once it is opened. Remembered per folder across visits.
 */
export function useFolderIncludesSubfolders(
  folder: string | null,
): readonly [boolean, (include: boolean) => void] {
  const { settings, updateSettingsWith } = useSettings()
  const include = folder === null || settings.folderPagesWithSubfolders.includes(folder)
  const setInclude = useCallback(
    (next: boolean) => {
      if (folder === null) {
        return
      }
      updateSettingsWith((current) => {
        const others = current.folderPagesWithSubfolders.filter((path) => path !== folder)
        return { folderPagesWithSubfolders: next ? [...others, folder] : others }
      })
    },
    [folder, updateSettingsWith],
  )
  return [include, setInclude]
}

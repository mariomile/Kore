import { useMemo } from 'react'
import { useQuery } from '@tanstack/react-query'
import { getVaultLayout, tagMemberFolders } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import {
  folderOption,
  isSetAsideFolder,
  SUGGESTION_LIMIT,
  type SuggestedFolder,
} from '@/lib/folders/folder-options'
import { useFolderChoices, type FolderChoices } from '@/lib/folders/use-folder-choices'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

export interface TypeFolderChoices extends FolderChoices {
  /**
   * The folders this type's notes already gather in, fullest first, each
   * saying how many live there; the chosen folder leads when it doesn't
   * exist yet (the type's first note will make it).
   */
  suggestions: readonly SuggestedFolder[]
  /** Under Default folder: where a note goes with no type folder (the new-note folder). */
  defaultDetail: string
}

/**
 * What a type's Folder picker offers, on the Mac popover and the iPhone
 * page alike: the shared folder choices opened down to the chosen folder,
 * with the folders the type's notes already live in suggested first.
 */
export function useTypeFolderChoices(tag: string, chosen: string | null): TypeFolderChoices {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const choices = useFolderChoices({ reveal: chosen })
  const { data: homes = [] } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'tag-member-folders', tag],
    // Twice the limit: archives are dropped below and must not starve the list.
    queryFn: () => tagMemberFolders(tag, SUGGESTION_LIMIT * 2),
    enabled: bridgeReady && graph !== null,
  })
  const suggestions = useMemo(() => {
    const exists = new Set(choices.all.map((option) => option.path))
    const pending: SuggestedFolder[] =
      chosen !== null && !exists.has(chosen)
        ? [{ ...folderOption(chosen), detail: 'Made with the first note' }]
        : []
    const lived = homes
      // An archive holding a few old notes is where they ended, not where new ones go.
      .filter(
        (home) =>
          home.path !== '' && exists.has(home.path) && !home.path.split('/').some(isSetAsideFolder),
      )
      .map((home): SuggestedFolder => {
        const option = folderOption(home.path)
        const count = `${home.count} ${home.count === 1 ? 'note' : 'notes'}`
        return { ...option, detail: option.parent === '' ? count : `${count} · ${option.parent}` }
      })
    return [...pending, ...lived].slice(0, SUGGESTION_LIMIT)
  }, [choices.all, homes, chosen])
  const fallback = getVaultLayout().newNoteFolder.replaceAll(/^\/+|\/+$/g, '')
  const defaultDetail = `Like any new note · ${fallback === '' ? 'vault root' : fallback}`
  return { ...choices, suggestions, defaultDetail }
}

import { useMemo } from 'react'
import { useQuery } from '@tanstack/react-query'
import { errorMessage, typeFoldersForNote } from '@kore/core'
import { suggestFolders, type FolderOption } from '@/lib/folders/folder-options'
import { useFolderChoices, type FolderChoices } from '@/lib/folders/use-folder-choices'
import {
  recentMoveDestinations,
  rememberMoveDestination,
} from '@/lib/folders/recent-move-destinations'
import { useFolderOperations, type MoveTarget } from '@/lib/folders/use-folder-operations'
import { folderOf } from '@/lib/notes/use-note-bulk-actions'
import { startOperation } from '@/lib/operations'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

export interface FolderPicker extends FolderChoices {
  /** Where the target sits now, checked in the list; `''` is the vault root. */
  current: string
  /**
   * One-tap destinations above the list while nothing is typed: the note's
   * type folders, then this device's latest destinations.
   */
  suggestions: readonly FolderOption[]
  /**
   * Move the target into `destination` (creating it when it's new). The
   * picker closes first; a failure surfaces in the operations toast.
   */
  choose: (destination: string) => void
}

const NO_FOLDERS: readonly string[] = []

/**
 * The state behind both Move to… pickers (the Mac dialog, the iPhone sheet):
 * the shared folder choices ({@link useFolderChoices}) opened down to the
 * target's own folder, suggestions, and the move itself. A folder never lists
 * itself or its subfolders as a destination.
 */
export function useFolderPicker(target: MoveTarget | null): FolderPicker {
  const { graph } = useGraph()
  const exclude = target?.kind === 'folder' ? target.path : null
  const current = target === null ? '' : folderOf(target.path)
  const choices = useFolderChoices({ exclude, reveal: current === '' ? null : current })
  const options = choices.all
  const notePath = target?.kind === 'note' ? target.path : null
  const { data: typeFolders = NO_FOLDERS } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'type-folders', notePath],
    queryFn: () => typeFoldersForNote(notePath!),
    enabled: notePath !== null && graph !== null && graph !== undefined,
  })
  const vault = graph?.root ?? null
  // Read once per target: the list must not reshuffle under the finger.
  const recent = useMemo(
    () => (target === null || vault === null ? [] : recentMoveDestinations(vault)),
    [target, vault],
  )
  const suggestions = useMemo(() => {
    // Only recent folders that still exist: a renamed or trashed one is not a
    // destination. A type's home may not exist yet; moving there creates it.
    const existing = new Set(options.map((option) => option.path))
    const live = recent.filter((folder) => existing.has(folder))
    return suggestFolders([...typeFolders, ...live], current, exclude)
  }, [options, typeFolders, recent, current, exclude])
  const { moveTo } = useFolderOperations()
  const choose = (destination: string): void => {
    choices.setQuery('')
    if (target === null) {
      return
    }
    if (vault !== null) {
      rememberMoveDestination(vault, destination)
    }
    // A note's move reports through its own batch toast; a folder's here.
    moveTo(target, destination).catch((cause: unknown) => {
      startOperation('Moving folder').fail(errorMessage(cause))
    })
  }
  return {
    ...choices,
    current,
    suggestions,
    choose,
  }
}

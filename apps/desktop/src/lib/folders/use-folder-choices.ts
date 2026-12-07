import { useMemo, useState } from 'react'
import { useFolderTree } from '@/hooks/use-folder-tree'
import {
  ancestorFolders,
  flattenFolders,
  pickFolders,
  visibleFolderRows,
  type FolderOption,
  type FolderPick,
  type FolderTreeRow,
} from '@/lib/folders/folder-options'

/**
 * The row a folder picker shows above the tree for "no folder of its own":
 * the vault root for a move, the default for a type.
 */
export interface FirstFolderRow {
  name: string
  detail?: string
  checked: boolean
  onChoose: () => void
}

export interface FolderChoices extends FolderPick {
  query: string
  setQuery: (query: string) => void
  /** Every folder (search runs over these), depth first. */
  all: readonly FolderOption[]
  /** The tree as it shows while nothing is typed: top level, then what's expanded. */
  rows: readonly FolderTreeRow[]
  /** Open or close a folder of the tree. */
  toggle: (path: string) => void
}

/**
 * The state every folder picker shares (Move to… on Mac and iPhone, a type's
 * home folder): the vault's folders as a tree while nothing is typed, the
 * folders matching the typed words best first once something is, and a new
 * folder when the typed path names none. `reveal` opens the tree down to that
 * folder so the current choice shows; `exclude` drops a folder and its
 * subtree (a folder never moves into itself).
 */
export function useFolderChoices({
  exclude = null,
  reveal = null,
}: {
  exclude?: string | null
  reveal?: string | null
}): FolderChoices {
  const tree = useFolderTree()
  const [query, setQuery] = useState('')
  const [expanded, setExpanded] = useState<ReadonlySet<string>>(
    () => new Set(reveal === null ? [] : ancestorFolders(reveal)),
  )
  const all = useMemo(() => (tree === null ? [] : flattenFolders(tree, exclude)), [tree, exclude])
  const pick = useMemo(() => pickFolders(all, query), [all, query])
  const rows = useMemo(
    () => (tree === null ? [] : visibleFolderRows(tree, expanded, exclude)),
    [tree, expanded, exclude],
  )
  const toggle = (path: string): void => {
    setExpanded((previous) => {
      const next = new Set(previous)
      if (!next.delete(path)) {
        next.add(path)
      }
      return next
    })
  }
  return { ...pick, query, setQuery, all, rows, toggle }
}

import { useMemo, type ReactElement } from 'react'
import { keepPreviousData, useQuery } from '@tanstack/react-query'
import { recentNotesByFolder, type FolderPeekNote, type FolderTreeFolder } from '@kore/core'
import { useFirstImages } from '@/hooks/use-note-card-images'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'
import { FolderCard } from './folder-card'
import { CARD_SECTION_CLASS } from './grid-card-classes'

interface FolderSubfoldersProps {
  /** The page's folder from the tree; renders nothing without subfolders. */
  folder: FolderTreeFolder | null
  /** The section's grid; the Mac page's columns unless the phone passes its own. */
  className?: string
  /** `compact` is the phone's half-width card: a shorter pocket, no date. */
  density?: 'regular' | 'compact'
}

/** A folder card's deck holds this many of the notes inside it. */
const PEEK_COUNT = 3

const NO_PEEKS: ReadonlyMap<string, readonly FolderPeekNote[]> = new Map()

/**
 * A folder page's subfolders as cards above its notes, Notion's child pages
 * made visual: each card is a folder with its three most recently edited
 * notes peeking out (the newest readable in front), then names the folder,
 * counts what it holds and says when it last changed. A card opens that subfolder's own page.
 * One indexed query for every card's peek, one for their pictures.
 */
export function FolderSubfolders({
  folder,
  className = CARD_SECTION_CLASS,
  density = 'regular',
}: FolderSubfoldersProps): ReactElement | null {
  const children = folder?.folders ?? []
  const paths = useMemo(() => children.map((child) => child.path), [children])
  const peeks = useFolderPeeks(paths)
  const pictures = useFirstImages(
    useMemo(
      () => [...peeks.values()].flatMap((notes) => (notes[0] === undefined ? [] : [notes[0].path])),
      [peeks],
    ),
  )
  if (children.length === 0) {
    return null
  }
  return (
    <ul aria-label="Subfolders" className={className}>
      {children.map((child) => (
        <li key={child.path} className="min-w-0">
          <FolderCard
            folder={child}
            peek={peeks.get(child.path)}
            pictures={pictures}
            compact={density === 'compact'}
          />
        </li>
      ))}
    </ul>
  )
}

function useFolderPeeks(paths: readonly string[]): ReadonlyMap<string, readonly FolderPeekNote[]> {
  const { graph } = useGraph()
  const { data } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'folder-peeks', paths],
    queryFn: () => recentNotesByFolder(paths, PEEK_COUNT),
    enabled: graph !== null && graph !== undefined && paths.length > 0,
    placeholderData: keepPreviousData,
  })
  return data ?? NO_PEEKS
}
